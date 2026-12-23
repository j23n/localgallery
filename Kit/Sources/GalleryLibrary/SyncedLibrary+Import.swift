import Automerge
import Crypto
import Foundation
import GalleryModel
import SyncKit

extension SyncedLibrary {
    public nonisolated func importFiles(_ urls: [URL]) -> AsyncThrowingStream<ImportProgress, any Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    try await self.bringIn(urls) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private enum Outcome: Sendable { case added(DocumentID), known, failed(String) }

    private nonisolated func bringIn(_ urls: [URL], report: @escaping @Sendable (ImportProgress) -> Void) async throws {
        let access = urls.map { url in AccessToFile(url) }
        defer { access.forEach { $0.stop() } }
        let items = ImportItem.find(in: urls)
        var progress = ImportProgress(done: 0, total: items.count)
        report(progress)
        await prepareTags(of: items)
        try await withThrowingTaskGroup(of: (ImportItem, Outcome).self) { group in
            var waiting = items.makeIterator()
            func next() { if let item = waiting.next() { group.addTask { (item, try await self.bringIn(item)) } } }
            // Decoding takes a lot of memory, so only a few at once.
            for _ in 0..<4 { next() }
            while let (item, outcome) = try await group.next() {
                progress.done += 1
                switch outcome {
                case .added(let id): progress.added.append(id.description)
                case .known: break
                case .failed(let reason): progress.failed.append(.init(name: item.original.lastPathComponent, reason: reason))
                }
                if progress.done % 20 == 0 || progress.done == progress.total { await publish() }
                report(progress)
                next()
            }
        }
        await wake()
        await startLooking()
    }

    private nonisolated func bringIn(_ item: ImportItem) async throws -> Outcome {
        do { return try await add(item) } catch is CancellationError { throw CancellationError() } catch let error as LibraryError {
            return .failed(error.errorDescription ?? "It can’t be read.")
        } catch { return .failed(SyncedLibrary.reason(error)) }
    }

    static func reason(_ error: any Error) -> String { (error as NSError).localizedDescription }

    private nonisolated func add(_ item: ImportItem) async throws -> Outcome {
        let hash = try Self.hash(of: item.original)
        guard let id = try await freeID(hash) else { return .known }
        let facts = try await configuration.reader.read(item.original)
        // The photo comes in all the same. The library looks at it again later.
        let sight = try? await look(at: facts.preview, isVideo: facts.duration != nil)
        // Thumbnails go up before what takes longer. The fields come last: a
        // photo without them isn't complete, and importing it again goes on.
        try await engine.attach(facts.thumb, to: id, as: "thumb")
        try await engine.attach(facts.preview, to: id, as: "preview")
        try await engine.attach(item.original, to: id, as: "original")
        if let raw = item.raw { try await engine.attach(raw, to: id, as: "raw") }
        if let live = item.live { try await engine.attach(live, to: id, as: "live") }
        let sidecar = item.sidecar.flatMap { try? Data(contentsOf: $0) }.map(Sidecar.init) ?? Sidecar()
        let people = await peopleIDs(sidecar.people), added = Stamp.text(configuration.now()), name = item.original.lastPathComponent
        let rawName = item.raw?.lastPathComponent
        let seen = try await steps(sight ?? Sight(), on: id)
        let own: Step = (id, { document in
            try document.put("name", name)
            try document.put("type", facts.type)
            try document.put("added", added)
            try document.set("rawName", rawName)
            try document.put(obj: .ROOT, key: "width", value: .Int(Int64(facts.width)))
            try document.put(obj: .ROOT, key: "height", value: .Int(Int64(facts.height)))
            if let duration = facts.duration { try document.put(obj: .ROOT, key: "duration", value: .F64(duration)) }
            try document.set("camera", facts.camera)
            try document.set("taken", facts.taken?.text)
            try document.set("place", facts.place?.text)
            try document.set("caption", sidecar.caption ?? facts.caption)
            for tag in sidecar.tags { try document.put(tag, in: "tags", Mark.me) }
            for step in seen.prefix(1) { try step.change(document) }
            for person in people { try document.put(person, in: "people", StoredPerson(person: person, by: Mark.me).text()) }
            try document.put("hash", hash)
        })
        try await engine.edit([own] + seen.dropFirst())
        for step in [own] + seen.dropFirst() { try await readAgain(step.id) }
        return .added(id)
    }

    /// The ID for a file's photo; nil when it's in the library. A photo in
    /// Recently Deleted comes back. One that was erased gets another ID,
    /// because the old one is used up on every device.
    private func freeID(_ hash: String) async throws -> DocumentID? {
        for number in 0..<100 {
            guard let id = Layout.photoID(hash: hash, variant: number == 0 ? "" : "again/\(number)") else { return nil }
            if let entry = catalog.photos[id.description] {
                if entry.photo.trashed != nil { try await perform(.restore([id.description])) }
                return nil
            }
            // Says whether the ID is used up. It leaves a new document empty,
            // which SyncKit doesn't keep.
            do { try await engine.edit(id) { _ in } } catch SyncError.deleted { continue }
            return id
        }
        return nil
    }

    nonisolated static func hash(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 4 << 20), !part.isEmpty {
            try Task.checkCancellation()
            hash.update(data: part)
        }
        return text(hash.finalize())
    }

    nonisolated static func text(_ digest: SHA256.Digest) -> String { digest.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }

    // MARK: People from sidecars

    /// Makes the people that the files name, before the photos that show them.
    private func prepareTags(of items: [ImportItem]) async {
        let names = Set(items.compactMap(\.sidecar).compactMap { try? Data(contentsOf: $0) }.flatMap { Sidecar($0).people })
        let known = Set(catalog.people.values.map(\.person.name))
        for name in names.subtracting(known).sorted() {
            guard let id = DocumentID.random(kind: Layout.person) else { continue }
            try? await engine.edit(id) { try $0.put("name", name) }
            try? await readAgain(id)
        }
    }

    private func peopleIDs(_ names: [String]) -> [String] {
        names.compactMap { name in catalog.people.values.filter { $0.person.name == name }.map(\.person.id).min().map(catalog.root) }
    }
}

/// Access to a file the person picked, which the system gives an app only
/// while it asks.
private struct AccessToFile: Sendable {
    #if canImport(Darwin)
    private let url: URL?
    init(_ url: URL) { self.url = url.startAccessingSecurityScopedResource() ? url : nil }
    func stop() { url?.stopAccessingSecurityScopedResource() }
    #else
    init(_ url: URL) {}
    func stop() {}
    #endif
}
