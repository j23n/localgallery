import Automerge
import Foundation
import GalleryModel
import SyncKit

/// Bringing in another app's library, such as Apple Photos.
///
/// Each photo's document says what the other app had (``StoredSource``). So an
/// import that stopped goes on where it was, and a later one brings only what
/// changed, on every device and without another list.
extension SyncedLibrary {
    public func imported(from contents: OutsideContents) -> Set<OutsidePhoto.ID> {
        let known = sources()
        return Set(contents.photos.lazy.map(\.id).filter { known[$0] != nil })
    }

    /// The photos here by their IDs in the other app.
    func sources() -> [String: String] {
        var result: [String: String] = [:]
        for (id, entry) in catalog.photos { for source in entry.sources.keys { result[source] = min(id, result[source] ?? id) } }
        return result
    }

    public nonisolated func importPhotos(_ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?) -> AsyncThrowingStream<OutsideProgress, any Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    try await self.importAfterTheLast {
                        let run = try await OutsideImport(contents, from: outside, album: album, into: self)
                        try await run.run { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One that was stopped still puts away what it was at. The next one waits
    /// for that, or both would copy the same photos.
    private func importAfterTheLast(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let last = lastImport
        let run = Task {
            await last?.value
            try Task.checkCancellation()
            try await work()
        }
        lastImport = Task { _ = await run.result }
        try await withTaskCancellationHandler { try await run.value } onCancel: { run.cancel() }
    }

    // MARK: Which photo here

    enum Target: Sendable {
        case new(DocumentID)
        case known(DocumentID)
        /// The person deleted it here.
        case deleted
    }

    /// The photo here for an original from the other app. Photos with the same
    /// original and the same edit are one photo. Another edit gets a photo of
    /// its own.
    func target(hash: String, edit: EditID?) async throws -> Target {
        var isErased = false
        for number in 0..<100 {
            guard let id = Layout.photoID(hash: hash, variant: number == 0 ? "" : "again/\(number)") else { break }
            if let entry = catalog.photos[id.description] {
                let isOther = !entry.sources.isEmpty && !entry.sources.values.contains { $0.edit == edit }
                if isOther { return try await variant(hash, edit ?? StoredEdit.original) }
                return entry.photo.trashed == nil ? .known(id) : .deleted
            }
            if try await isUsedUp(id) {
                isErased = true
                continue
            }
            return isErased ? .deleted : .new(id)
        }
        return .deleted
    }

    private func variant(_ hash: String, _ edit: EditID) async throws -> Target {
        guard let id = Layout.photoID(hash: hash, variant: edit) else { return .deleted }
        if let entry = catalog.photos[id.description] { return entry.photo.trashed == nil ? .known(id) : .deleted }
        return try await isUsedUp(id) ? .deleted : .new(id)
    }

    /// Whether something with this ID was deleted for good. Asking leaves a new
    /// document empty, which SyncKit doesn't keep.
    func isUsedUp(_ id: DocumentID) async throws -> Bool {
        do { try await engine.edit(id) { _ in } } catch SyncError.deleted { return true }
        return false
    }

    /// The import needs more room than this to go on.
    var reserve: Int64 { configuration.reservedSpace }

    func checkRoom(for bytes: Int64) throws {
        guard let free = configuration.freeSpace(configuration.folder), free < bytes * 2 + reserve else { return }
        let text = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        throw LibraryError.failed("This \(device) is almost full, with \(text) left. \(goOn(when: "has more room")) What’s copied so far is safe.")
    }

    private nonisolated var device: String {
        switch configuration.deviceKind {
        case .mac: "Mac"
        case .phone: "iPhone"
        case .pad: "iPad"
        }
    }

    /// A Mac's import has a button for that. The others copy by themselves.
    nonisolated func goOn(when reason: String) -> String {
        configuration.deviceKind == .mac ? "Resume the import when this Mac \(reason)." : "LocalGallery goes on when this \(device) \(reason)."
    }
}

// MARK: Writing

extension SyncedLibrary {
    struct OutsideFiles: Sendable {
        var original: URL
        var hash: String
        var raw: URL?
        var live: URL?
    }

    /// The offset for a date without a time zone: the file's, or this device's.
    private nonisolated static func offset(at date: Date?, _ file: CaptureDate? = nil) -> Int {
        file?.offset ?? TimeZone.current.secondsFromGMT(for: date ?? Date())
    }

    nonisolated func add(_ photo: OutsidePhoto, _ files: OutsideFiles, _ edit: OutsideImport.FinishedEdit?, as id: DocumentID) async throws {
        let facts = try await configuration.reader.read(files.original)
        // A photo without them gets its turn after the import.
        let sight = try? await look(at: facts.preview, isVideo: facts.duration != nil)
        try await engine.attach(facts.thumb, to: id, as: "thumb")
        try await engine.attach(facts.preview, to: id, as: "preview")
        try await engine.attach(files.original, to: id, as: "original")
        if let raw = files.raw { try await engine.attach(raw, to: id, as: "raw") }
        if let live = files.live { try await engine.attach(live, to: id, as: "live") }
        let stored = try await attach(edit, of: photo, to: id, after: nil)
        let added = Stamp.text(photo.added ?? configuration.now()), rawName = photo.file(.raw)?.name
        var source = StoredSource(photo)
        source.edit = edit?.id
        if edit == nil { source.edited = nil }
        let seen = try await steps(sight ?? Sight(), on: id)
        // The fields come last: a photo without them isn't complete, and the
        // next run brings it again.
        let own: Step = (id, { [source] document in
            try document.put("name", photo.name)
            try document.put("type", facts.type)
            try document.put("added", added)
            try document.set("rawName", rawName)
            try document.put(obj: .ROOT, key: "width", value: .Int(Int64(facts.width)))
            try document.put(obj: .ROOT, key: "height", value: .Int(Int64(facts.height)))
            if let duration = facts.duration { try document.put(obj: .ROOT, key: "duration", value: .F64(duration)) }
            try document.set("camera", facts.camera)
            try document.set("burst", photo.burst)
            _ = try source.merge(into: document, old: nil, offset: Self.offset(at: photo.taken, facts.taken))
            // A date that the other app doesn't have may be in the file.
            if document.string("taken") == nil { try document.set("taken", facts.taken?.text) }
            if let stored, let edit {
                try document.put(edit.id, in: "edits", stored)
                try document.put("edit", edit.id)
            }
            for step in seen.prefix(1) { try step.change(document) }
            try source.write(to: document, as: photo.id)
            try document.put("hash", files.hash)
        })
        try await engine.edit([own] + seen.dropFirst())
        for step in [own] + seen.dropFirst() { try await readAgain(step.id) }
    }

    /// Adds a finished picture's files, before anything shows it.
    /// - Returns: its entry in `edits`; nil when there's none to add.
    private nonisolated func attach(_ edit: OutsideImport.FinishedEdit?, of photo: OutsidePhoto, to id: DocumentID, after shown: EditID?) async throws -> String? {
        guard let edit, let files = edit.files else { return nil }
        try await engine.attach(files.facts.thumb, to: id, as: PhotoEntry.blob(.thumb, edit.id))
        try await engine.attach(files.facts.preview, to: id, as: PhotoEntry.blob(.preview, edit.id))
        try await engine.attach(files.picture, to: id, as: "render." + edit.id)
        if let live = files.live { try await engine.attach(live, to: id, as: "live." + edit.id) }
        return try await StoredEdit(at: Stamp.text(photo.edited ?? configuration.now()), device: deviceID(), from: shown.map { [$0] } ?? [],
                                    base: StoredEdit.original, steps: nil, file: files.picture.pathExtension.lowercased()).text()
    }

    /// Brings what the other app has into a photo that's here.
    /// - Parameter edit: the edit it has there; nil for none. Without files,
    ///   it's only noted.
    /// - Returns: whether something is different here and stays.
    func merge(_ photo: OutsidePhoto, _ edit: OutsideImport.FinishedEdit?, into id: DocumentID) async throws -> Bool {
        let entry = try entry(id.description), old = entry.sources[photo.id], isHere = edit.map { wanted in entry.photo.edits.contains { $0.id == wanted.id } } ?? false
        let shown = entry.photo.shownEdit
        // An edit goes where the last one is still shown, or none was made.
        let isUntouched = old == nil ? entry.photo.edits.isEmpty : shown == old?.edit
        let stored = isUntouched && !isHere ? try await attach(edit, of: photo, to: id, after: shown) : nil
        var source = StoredSource(photo)
        source.edit = edit?.id
        source.albums = old?.albums ?? []
        if edit == nil { source.edited = nil }
        let offset = Self.offset(at: photo.taken)
        let isKept = try await engine.edit(id) { [source] document in
            // Another device may have changed it since.
            let old = StoredSource.all(in: document)[photo.id]
            var isKept = try source.merge(into: document, old: old, offset: offset)
            if let stored, let edit { try document.put(edit.id, in: "edits", stored) }
            let now = document.string("edit").flatMap { $0 == StoredEdit.original ? nil : $0 }
            if source.edit != old?.edit, source.edit != now {
                if now == shown, isUntouched, source.edit == nil || stored != nil || isHere {
                    try document.put("edit", source.edit ?? StoredEdit.original)
                } else { isKept = true }
            }
            try source.write(to: document, as: photo.id)
            return isKept
        }
        try await readAgain(id)
        return isKept
    }
}
