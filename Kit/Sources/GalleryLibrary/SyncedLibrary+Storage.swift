import Foundation
import GalleryModel
import SyncKit

/// Which files stay on this device. Thumbnails always do. The others may only
/// be in the store, and come back when they're opened.
extension SyncedLibrary {
    /// A file in the library, and a photo that has it.
    struct StoredFile: Sendable {
        var photo: String
        var blob: BlobReference
        var isThumb = false
    }

    var keepsOriginals: Bool { notes.keepsOriginals ?? configuration.keepsOriginals }

    public func setKeepsOriginals(_ keeps: Bool) async throws {
        notes.keepsOriginals = keeps
        notes.save()
        await publish()
        startTransfers()
    }

    /// Adds up what's here and what could go. It runs after every change, so
    /// it counts a file twice that two photos share.
    func measure() {
        // Nothing may go while no store has it.
        let waiting = status.phase == .off || !configuration.confirmsUploads ? nil : waiting
        var here: Int64 = 0, free: Int64 = 0
        for entry in catalog.photos.values {
            for name in entry.here {
                guard let blob = entry.blobs[name] else { continue }
                here += Int64(blob.size)
                if let waiting, Self.isOriginal(name), waiting.isEmpty || !waiting.contains(blob) { free += Int64(blob.size) }
            }
        }
        status.localBytes = here
        status.storage.keepsOriginals = keepsOriginals
        status.storage.freeable = free
    }

    /// Whether it's one of the large files: the original, what belongs to it,
    /// or a finished picture.
    private static func isOriginal(_ name: String) -> Bool { !name.hasPrefix("thumb") && !name.hasPrefix("preview") }

    // MARK: Fetching

    /// The files that fit on the device, up to the first that doesn't.
    func fitting(_ files: [StoredFile]) -> [StoredFile] {
        status.storage.missing = 0
        guard let free = configuration.freeSpace(configuration.folder) else { return files }
        // Without all originals, some more stays free, or the device would
        // delete previews to make room and then fetch them again.
        var room = free - configuration.reserve - (keepsOriginals ? 0 : 2 * margin)
        let end = files.firstIndex { file in
            room -= Int64(file.blob.size)
            return room < 0 && !file.isThumb
        }
        guard let end else { return files }
        if keepsOriginals { status.storage.missing = files[end...].reduce(0) { $0 + Int64($1.blob.size) } }
        return Array(files[..<end])
    }

    private var margin: Int64 { configuration.reserve / 5 }

    /// Fetches what only the store has, before this device leaves the library
    /// there. It all stays here until ``letGo()``, or when this fails.
    func fetchEverything() async throws {
        let missing = try await engine.blobsElsewhere(), bytes = missing.reduce(Int64(0)) { $0 + Int64($1.size) }
        if let free = configuration.freeSpace(configuration.folder), free < bytes {
            let (needed, room) = (bytes.formatted(.byteCount(style: .file)), free.formatted(.byteCount(style: .file)))
            throw LibraryError.failed("Originals that aren’t on this device have to come here first. They need \(needed), and \(room) are free. Make room, and try again.")
        }
        holdsEverything = true
        let result: Result<Void, any Error>
        do {
            for blob in missing {
                // One that can't be read here isn't lost: another device may bring it.
                do { try await engine.download(blob) } catch is SyncError {}
            }
            result = .success(())
        } catch {
            letGo()
            result = .failure(error)
        }
        for photo in catalog.photos.keys { lookForFiles(of: photo) }
        await publish()
        try result.get()
    }

    func letGo() { holdsEverything = false }

    // MARK: Deleting

    /// Deletes files here when the device gets full and the store has them:
    /// first the originals, then the previews, of the oldest photos first.
    func makeRoom() async throws {
        guard !keepsOriginals, !holdsEverything, let free = configuration.freeSpace(configuration.folder), free < configuration.reserve else { return }
        let missing = configuration.reserve + margin - free
        let freed = try await evict(deletable { Self.isOriginal($0) }, upTo: missing)
        if freed < missing { _ = try await evict(deletable { $0.hasPrefix("preview") }, upTo: missing - freed) }
    }

    public func freeUpSpace() async throws -> Int64 {
        do { return try await evict(deletable { Self.isOriginal($0) }) } catch is CancellationError { throw CancellationError() } catch {
            throw LibraryError.failed(Self.sentence(error))
        }
    }

    /// Files on this device that have gone up, those of the oldest photos first.
    private func deletable(_ isWanted: (String) -> Bool) -> [StoredFile] {
        let recently = configuration.now().addingTimeInterval(-60)
        readAt = readAt.filter { $0.value > recently }
        guard let waiting, status.phase != .off, !holdsEverything, configuration.confirmsUploads else { return [] }
        var result: [StoredFile] = [], known: Set<BlobReference> = []
        for entry in catalog.photos.values.sorted(by: { ($0.photo.sortDate, $0.photo.id) < ($1.photo.sortDate, $1.photo.id) }) {
            for (name, blob) in entry.blobs.sorted(by: { $0.key < $1.key })
                where entry.here.contains(name) && isWanted(name) && !waiting.contains(blob) && known.insert(blob).inserted {
                result.append(StoredFile(photo: entry.photo.id, blob: blob))
            }
        }
        return result
    }

    /// Deletes files here until `limit` bytes are free, as far as SyncKit
    /// allows it: the store has to have all of a file. Returns the bytes.
    private func evict(_ files: [StoredFile], upTo limit: Int64 = .max) async throws -> Int64 {
        var freed: Int64 = 0, gone: Set<BlobReference> = []
        var failure: (any Error)?
        for file in files where freed < limit && failure == nil {
            // Someone may have opened it meanwhile.
            guard readAt[file.blob] == nil else { continue }
            do {
                try Task.checkCancellation()
                guard try await engine.evict(file.blob) else { continue }
            } catch {
                failure = error
                continue
            }
            freed += Int64(file.blob.size)
            gone.insert(file.blob)
        }
        if !gone.isEmpty {
            for (id, entry) in catalog.photos where !gone.isDisjoint(with: entry.blobs.values) { lookForFiles(of: id) }
            await publish()
        }
        if let failure { throw failure }
        return freed
    }
}
