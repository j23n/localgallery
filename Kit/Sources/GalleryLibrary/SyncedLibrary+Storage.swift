import Foundation
import GalleryModel
import SyncKit

/// Which files stay on this device. Thumbnails always do. The others may only
/// be in the store, and come back when they're opened.
extension SyncedLibrary {
    /// A file in the library, and a photo that has it.
    struct StoredFile: Sendable {
        var photo: String
        var file: PhotoNote.File
    }

    /// The references of files by their keys, a few photos at a time.
    func references(to files: [StoredFile]) async -> [UInt64: BlobReference] {
        let photos = Array(Set(files.map(\.photo))), wanted = Set(files.map(\.file.key)), size = 1000
        var result: [UInt64: BlobReference] = [:]
        for start in stride(from: 0, to: photos.count, by: size) {
            for entry in catalog.index.entries(photos[start..<min(start + size, photos.count)]) {
                for blob in entry.blobs.values where wanted.contains(blob.key) { result[blob.key] = blob }
            }
            // The screens may be waiting for something.
            await Task.yield()
        }
        return result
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
        for note in catalog.notes.values {
            for file in note.files where file.isHere {
                here += file.size
                if let waiting, file.kind == .original, waiting.isEmpty || !waiting.contains(file.key) { free += file.size }
            }
        }
        status.libraryBytes = catalog.photos.reduce(0) { $0 + $1.originalBytes }
        status.localBytes = here
        status.storage.keepsOriginals = keepsOriginals
        status.storage.freeable = free
    }

    // MARK: Fetching

    /// The files that fit on the device, up to the first that doesn't.
    func fitting(_ files: [StoredFile]) -> [StoredFile] {
        status.storage.missing = 0
        guard let free = configuration.freeSpace(configuration.folder) else { return files }
        // Without all originals, some more stays free, or the device would
        // delete previews to make room and then fetch them again.
        var room = free - configuration.reserve - (keepsOriginals ? 0 : 2 * margin)
        let end = files.firstIndex { file in
            room -= file.file.size
            return room < 0 && file.file.kind != .thumb
        }
        guard let end else { return files }
        if keepsOriginals { status.storage.missing = files[end...].reduce(0) { $0 + $1.file.size } }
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
        for photo in Array(catalog.notes.keys) { lookForFiles(of: photo) }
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
        let freed = try await evict(deletable(.original), upTo: missing)
        if freed < missing { _ = try await evict(deletable(.preview), upTo: missing - freed) }
    }

    public func freeUpSpace() async throws -> Int64 {
        do { return try await evict(deletable(.original)) } catch is CancellationError { throw CancellationError() } catch {
            throw LibraryError.failed(Self.sentence(error))
        }
    }

    /// Files on this device that have gone up, those of the oldest photos first.
    private func deletable(_ kind: PhotoNote.File.Kind) -> [StoredFile] {
        let recently = configuration.now().addingTimeInterval(-60)
        readAt = readAt.filter { $0.value > recently }
        guard let waiting, status.phase != .off, !holdsEverything, configuration.confirmsUploads else { return [] }
        var result: [StoredFile] = [], known: Set<UInt64> = []
        for photo in catalog.photos.reversed() {
            for file in catalog.notes[photo.id]?.files ?? [] where file.isHere && file.kind == kind && !waiting.contains(file.key) && known.insert(file.key).inserted {
                result.append(StoredFile(photo: photo.id, file: file))
            }
        }
        return result
    }

    /// Deletes files here until `limit` bytes are free, as far as SyncKit
    /// allows it: the store has to have all of a file. Returns the bytes.
    private func evict(_ files: [StoredFile], upTo limit: Int64 = .max) async throws -> Int64 {
        var freed: Int64 = 0, gone: Set<UInt64> = []
        var failure: (any Error)?
        for file in files where freed < limit && failure == nil {
            // Someone may have opened it meanwhile.
            guard let blob = catalog.entry(file.photo)?.blobs.values.first(where: { $0.key == file.file.key }), readAt[blob] == nil else { continue }
            do {
                try Task.checkCancellation()
                guard try await engine.evict(blob) else { continue }
            } catch {
                failure = error
                continue
            }
            freed += file.file.size
            gone.insert(file.file.key)
        }
        if !gone.isEmpty {
            for (id, note) in catalog.notes where note.files.contains(where: { gone.contains($0.key) }) { lookForFiles(of: id) }
            await publish()
        }
        if let failure { throw failure }
        return freed
    }
}
