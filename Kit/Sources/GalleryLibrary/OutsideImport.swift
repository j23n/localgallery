import Foundation
import GalleryModel
import SyncKit

/// One run of an import.
actor OutsideImport {
    private let contents: OutsideContents, outside: any OutsideLibrary, library: SyncedLibrary
    private let photos: [OutsidePhoto]
    private let folder: URL
    private let albums: AlbumPlan
    /// The photos here by their IDs in the other app.
    private var known: [String: String]
    private var progress: OutsideProgress
    /// Photos that are here now, but not yet in their albums.
    private var toFile: [(photo: String, id: String)] = []
    /// Originals that some task works on. Others with the same one wait.
    private var busy: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var published = ContinuousClock.now, pause = Duration.seconds(2)

    /// Where the albums' photos go.
    private struct AlbumPlan: Sendable {
        /// Each album's document here. Those that were deleted here are missing.
        var ids: [String: DocumentID] = [:]
        /// The albums of each photo, with the photo's place in them.
        var places: [String: [String: Int]] = [:]
    }

    init(_ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?, into library: SyncedLibrary) async throws {
        self.contents = contents
        self.outside = outside
        self.library = library
        photos = contents.photos(in: album)
        folder = try Self.makeFolder()
        known = await library.sources()
        progress = OutsideProgress(total: photos.count, totalBytes: photos.reduce(0) { $0 + $1.bytes })
        var plan = AlbumPlan()
        plan.ids = try await library.makeAlbums(contents.albums, for: album)
        for item in contents.albums where plan.ids[item.id] != nil && item.kind == .album {
            for (index, photo) in item.photos.enumerated() { plan.places[photo, default: [:]][item.id] = index }
        }
        albums = plan
    }

    /// The other app's files are readable here for a moment. What a run left
    /// that was stopped hard goes now.
    static func makeFolder() throws -> URL {
        let manager = FileManager.default, prefix = "LocalGallery-import-", place = manager.temporaryDirectory
        for name in (try? manager.contentsOfDirectory(atPath: place.path)) ?? [] where name.hasPrefix(prefix) {
            let old = place.appendingPathComponent(name)
            let date = try? manager.attributesOfItem(atPath: old.path)[.modificationDate] as? Date
            if let date, date.timeIntervalSinceNow < -86_400 { try? manager.removeItem(at: old) }
        }
        let folder = place.appendingPathComponent(prefix + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    func run(report: @escaping @Sendable (OutsideProgress) -> Void) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        report(progress)
        do {
            let failed = try await copy(photos, isLast: false, report)
            // Some only fail once, such as a download.
            _ = try await copy(failed, isLast: true, report)
        } catch {
            // What was copied still gets into its albums.
            try? await fileAlbums()
            await library.publish()
            await library.startLooking()
            throw error
        }
        try await fileAlbums()
        try await library.sortAlbums(contents.albums.filter { albums.ids[$0.id] != nil }, photos: known)
        await library.publish()
        await library.wake()
        await library.startLooking()
        report(progress)
    }

    // MARK: Going through the photos

    private enum Outcome: Sendable {
        /// `trouble` says what didn't come along.
        case added(String, trouble: String?)
        case updated(String, isKept: Bool, trouble: String?)
        /// Its original was here already.
        case matched(String, isKept: Bool, trouble: String?)
        case same(String)
        case deleted
        case failed(String, isOffline: Bool)
    }

    /// - Parameter isLast: whether what fails now counts as failed.
    /// - Returns: what failed.
    private func copy(_ photos: [OutsidePhoto], isLast: Bool, _ report: @escaping @Sendable (OutsideProgress) -> Void) async throws -> [OutsidePhoto] {
        var again: [OutsidePhoto] = [], offline = 0
        try await withThrowingTaskGroup(of: (OutsidePhoto, Outcome).self) { group in
            var waiting = photos.makeIterator()
            func next() { if let photo = waiting.next() { group.addTask { (photo, try await self.bringIn(photo)) } } }
            // Decoding takes a lot of memory, so only a few at once.
            for _ in 0..<4 { next() }
            while let (photo, outcome) = try await group.next() {
                try Task.checkCancellation()
                if case .failed(let reason, let isOffline) = outcome {
                    offline = isOffline ? offline + 1 : 0
                    guard isLast else {
                        again.append(photo)
                        if offline == 20 { throw LibraryError.failed("Photos can’t download originals from iCloud right now. \(library.goOn(when: "is online again")) What’s copied so far is safe.") }
                        next()
                        continue
                    }
                    fail(photo, reason)
                } else {
                    offline = 0
                    note(outcome, photo)
                }
                progress.done += 1
                progress.doneBytes += photo.bytes
                progress.date = photo.taken ?? progress.date
                if toFile.count >= 50 { try await fileAlbums() }
                await publish()
                report(progress)
                next()
            }
        }
        return again
    }

    private func note(_ outcome: Outcome, _ photo: OutsidePhoto) {
        let id: String, trouble: String?
        switch outcome {
        case .added(let new, let text):
            progress.added += 1
            (id, trouble) = (new, text)
        case .updated(let old, let isKept, let text):
            progress.updated += 1
            if isKept { progress.kept.append(photo.name) }
            (id, trouble) = (old, text)
        case .matched(let old, let isKept, let text):
            progress.matched += 1
            if isKept { progress.kept.append(photo.name) }
            (id, trouble) = (old, text)
        case .same(let old): (id, trouble) = (old, nil)
        case .deleted:
            progress.deleted += 1
            return
        case .failed: return
        }
        if let trouble { fail(photo, trouble) }
        known[photo.id] = id
        toFile.append((photo.id, id))
    }

    private func fail(_ photo: OutsidePhoto, _ reason: String) {
        progress.failed.append(.init(name: photo.name, reason: reason))
        progress.failedPhotos.insert(photo.id)
    }

    /// Shows what's new, seldom enough that a large library has time for more
    /// than that.
    private func publish() async {
        guard ContinuousClock.now - published > pause else { return }
        let start = ContinuousClock.now
        await library.publish()
        published = .now
        pause = max(.seconds(2), (published - start) * 10)
    }

    private func fileAlbums() async throws {
        let photos = toFile
        toFile = []
        try await library.file(photos, places: albums.places, albums: albums.ids)
    }

    // MARK: One photo

    private func bringIn(_ photo: OutsidePhoto) async throws -> Outcome {
        let place = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: place) }
        do {
            if let id = known[photo.id] { return try await update(id, photo, place) }
            return try await add(photo, place)
        } catch is CancellationError { throw CancellationError() } catch let error as FullDisk { throw error.reason } catch LibraryError.notReachable {
            return .failed("It’s only in iCloud, and it can’t be downloaded right now.", isOffline: true)
        } catch let error as LibraryError { return .failed(error.errorDescription ?? "It can’t be read.", isOffline: false) } catch {
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace { try await library.checkRoom(for: .max / 4) }
            return .failed(SyncedLibrary.reason(error), isOffline: false)
        }
    }

    /// Ends the run, unlike what goes wrong with one photo.
    private struct FullDisk: Error { var reason: any Error }

    private func fetch(_ file: OutsideFile, of photo: OutsidePhoto, _ place: URL) async throws -> URL {
        do { try await library.checkRoom(for: file.bytes ?? 0) } catch { throw FullDisk(reason: error) }
        // Each in a folder of its own, because their names can be the same.
        let folder = place.appendingPathComponent(file.part.rawValue), name = file.name.replacingOccurrences(of: "/", with: "-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try await outside.copy(file, of: photo, to: url)
        return url
    }

    /// Nil when the photo has no such file.
    private func fetch(_ part: OutsideFile.Part, of photo: OutsidePhoto, _ place: URL) async throws -> URL? {
        guard let file = photo.file(part) else { return nil }
        return try await fetch(file, of: photo, place)
    }

    private func add(_ photo: OutsidePhoto, _ place: URL) async throws -> Outcome {
        guard let file = photo.file(.original) else { throw LibraryError.failed("Photos has no original of it.") }
        let original = try await fetch(file, of: photo, place), hash = try await Self.hash(original)
        await claim(hash)
        defer { release(hash) }
        let edit = try await edit(of: photo, place)
        switch try await library.target(hash: hash, edit: edit?.id) {
        case .deleted: return .deleted
        case .known(let id):
            let finished = try await finish(edit, of: photo, place)
            let isKept = try await library.merge(photo, finished.edit, into: id)
            return .matched(id.description, isKept: isKept, trouble: finished.trouble)
        case .new(let id):
            let finished = try await finish(edit, of: photo, place)
            let raw = try await fetch(.raw, of: photo, place)
            let live = try await fetch(.live, of: photo, place)
            try await library.add(photo, .init(original: original, hash: hash, raw: raw, live: live), finished.edit, as: id)
            return .added(id.description, trouble: finished.trouble)
        }
    }

    private func update(_ id: String, _ photo: OutsidePhoto, _ place: URL) async throws -> Outcome {
        guard let entry = await library.catalog.photos[id], entry.photo.trashed == nil, let old = entry.sources[photo.id], let document = DocumentID(id) else { return .deleted }
        var new = StoredSource(photo)
        new.albums = old.albums
        let hasSameEdit = photo.isEdited ? old.edit != nil && old.edited != nil && old.edited == new.edited : old.edit == nil
        if hasSameEdit { new.edit = old.edit }
        if new == old { return .same(id) }
        guard !hasSameEdit else {
            return try await .updated(id, isKept: library.merge(photo, old.edit.map { FinishedEdit(id: $0) }, into: document), trouble: nil)
        }
        let edit = try await edit(of: photo, place)
        // The recipe says that it's the same after all.
        if let edit, edit.id == old.edit {
            new.edit = edit.id
            if new == old { return .same(id) }
            return try await .updated(id, isKept: library.merge(photo, FinishedEdit(id: edit.id), into: document), trouble: nil)
        }
        // The person made another one here, which stays.
        let isTouched = entry.photo.shownEdit != old.edit
        let finished = isTouched ? (edit: edit.map { FinishedEdit(id: $0.id) }, trouble: nil) : try await finish(edit, of: photo, place)
        return try await .updated(id, isKept: library.merge(photo, finished.edit, into: document), trouble: finished.trouble)
    }

    // MARK: Edits

    /// The finished picture of an edit, on its way into the library.
    struct FinishedEdit: Sendable {
        var id: EditID
        /// Nil when the library has it, or doesn't want it.
        var files: (picture: URL, live: URL?, facts: MediaFacts)?
    }

    /// Which edit a photo has. The recipe says so. Without one, the finished
    /// picture does.
    private func edit(of photo: OutsidePhoto, _ place: URL) async throws -> (id: EditID, picture: URL?)? {
        guard let picture = photo.file(.edited) else { return nil }
        if let recipe = photo.file(.recipe) {
            let url = try await fetch(recipe, of: photo, place)
            return (Layout.editID(recipe: try await Self.hash(url)), nil)
        }
        let url = try await fetch(picture, of: photo, place)
        return (Layout.editID(recipe: try await Self.hash(url)), url)
    }

    /// Fetches the finished picture. A photo with one that can't be read still
    /// comes, without the edit, and the next run tries again.
    private func finish(_ edit: (id: EditID, picture: URL?)?, of photo: OutsidePhoto, _ place: URL) async throws -> (edit: FinishedEdit?, trouble: String?) {
        guard let edit, let file = photo.file(.edited) else { return (nil, nil) }
        do {
            let picture: URL
            if let url = edit.picture { picture = url } else { picture = try await fetch(file, of: photo, place) }
            let facts = try await library.configuration.reader.read(picture)
            let live = try await fetch(.editedLive, of: photo, place)
            return (FinishedEdit(id: edit.id, files: (picture, live, facts)), nil)
        } catch let error as LibraryError where error != .notReachable {
            return (nil, "It came without its edit. " + (error.errorDescription ?? ""))
        }
    }

    // MARK: One at a time

    /// Waits until no other task works on the same original.
    private func claim(_ hash: String) async {
        if busy[hash] == nil { busy[hash] = [] } else { await withCheckedContinuation { busy[hash]?.append($0) } }
    }

    private func release(_ hash: String) {
        guard var waiting = busy[hash], !waiting.isEmpty else { return busy[hash] = nil }
        let next = waiting.removeFirst()
        busy[hash] = waiting
        next.resume()
    }

    /// Not on the actor, because a long video takes a while.
    @concurrent private nonisolated static func hash(_ file: URL) async throws -> String { try SyncedLibrary.hash(of: file) }
}
