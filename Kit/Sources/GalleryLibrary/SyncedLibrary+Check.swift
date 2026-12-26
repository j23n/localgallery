import Foundation
import Crypto
import GalleryModel
import SyncKit

/// Comparing the library with another app's, before the person gives that up.
extension SyncedLibrary {
    public nonisolated func check(_ contents: OutsideContents) -> AsyncThrowingStream<OutsideCheck, any Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    try await self.compare(contents) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Not on the actor, because it reads every file.
    private nonisolated func compare(_ contents: OutsideContents, report: @escaping @Sendable (OutsideCheck) -> Void) async throws {
        let known = await sources(), entries = await catalog.photos
        var check = OutsideCheck(total: contents.photos.count)
        report(check)
        // Two photos there can be one here.
        var results: [String: Bool] = [:]
        for photo in contents.photos {
            try Task.checkCancellation()
            if let id = known[photo.id], let entry = entries[id] {
                if entry.photo.trashed != nil { check.deleted += 1 } else {
                    let isGood: Bool
                    if let result = results[id] { isGood = result } else { isGood = try await isReadable(entry, photo) }
                    results[id] = isGood
                    if isGood { check.good += 1 } else { check.damaged.append(photo.name) }
                }
            } else { check.missing.append(photo.name) }
            check.done += 1
            report(check)
        }
        let there = Set(contents.photos.map(\.id))
        check.gone = known.keys.filter { !there.contains($0) }.count
        await compareAlbums(contents, known, &check)
        report(check)
    }

    /// Whether the photo has all its files, and those on this device are as
    /// they were copied.
    private nonisolated func isReadable(_ entry: PhotoEntry, _ photo: OutsidePhoto) async throws -> Bool {
        let source = entry.sources[photo.id]
        guard Self.hasFiles(entry, of: photo) else { return false }
        if photo.isEdited, source?.edit == nil { return false }
        for (name, blob) in entry.blobs where engine.isOnDevice(blob) {
            var hash = SHA256()
            do {
                for start in stride(from: 0, to: blob.size, by: 16 << 20) {
                    try Task.checkCancellation()
                    hash.update(data: try await engine.read(blob, in: start..<min(start + 16 << 20, blob.size)))
                }
            } catch is CancellationError { throw CancellationError() } catch { return false }
            if name == "original", Self.text(hash.finalize()) != entry.hash { return false }
        }
        return true
    }

    public func backedUp(from contents: OutsideContents, comparing outside: (any OutsideLibrary)?) async throws -> Set<OutsidePhoto.ID> {
        // The files alone wouldn't do: another device finds them by what this
        // one says about the photos.
        guard await engine.phase == .on, try await !engine.hasUnsentEdits() else { return [] }
        // A folder may be on this device only, so what's in it is no second copy.
        guard configuration.places?.isFolder != true else { return [] }
        let waiting = try await Set(engine.blobsToUpload()), known = sources()
        var result: Set<OutsidePhoto.ID> = []
        for photo in contents.photos {
            try Task.checkCancellation()
            guard let id = known[photo.id], let entry = catalog.photos[id], entry.photo.trashed == nil, let old = entry.sources[photo.id] else { continue }
            var now = StoredSource(photo)
            now.edit = old.edit
            now.albums = old.albums
            // Something changed there since, or didn't come along.
            guard now == old, Self.hasFiles(entry, of: photo), Self.hasEdit(old.edit, entry, of: photo), waiting.isDisjoint(with: entry.blobs.values) else { continue }
            if let outside {
                guard try await isReadable(entry, photo), try await isOriginal(of: photo, in: outside, entry.hash) else { continue }
            }
            result.insert(photo.id)
        }
        return result
    }

    /// Whether the other app's original still is the one that was copied.
    private nonisolated func isOriginal(of photo: OutsidePhoto, in outside: any OutsideLibrary, _ hash: String) async throws -> Bool {
        guard let file = photo.file(.original) else { return false }
        let folder = try OutsideImport.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("original")
        do {
            try await outside.copy(file, of: photo, to: url)
            return try Self.hash(of: url) == hash
        } catch is CancellationError { throw CancellationError() } catch { return false }
    }

    private static func hasFiles(_ entry: PhotoEntry, of photo: OutsidePhoto) -> Bool {
        [(OutsideFile.Part.original, "original"), (.raw, "raw"), (.live, "live")].allSatisfy { part, name in photo.file(part) == nil || entry.blobs[name] != nil }
    }

    /// An edit is only noted when the person had made another one here.
    private static func hasEdit(_ edit: EditID?, _ entry: PhotoEntry, of photo: OutsidePhoto) -> Bool {
        guard photo.isEdited else { return edit == nil }
        guard let edit, entry.blobs["render." + edit] != nil else { return false }
        return photo.file(.editedLive) == nil || entry.blobs["live." + edit] != nil
    }

    /// Photos that were added here don't count, nor what was deleted here.
    private func compareAlbums(_ contents: OutsideContents, _ known: [String: String], _ check: inout OutsideCheck) {
        for item in contents.albums where item.kind == .album {
            guard let id = Layout.albumID(outside: item.id), let album = catalog.albums[id.description]?.album else { continue }
            check.albums += 1
            let members = Set(album.photos)
            var seen: Set<String> = []
            let there = item.photos.compactMap { photo -> String? in
                guard let id = known[photo], let entry = catalog.photos[id], entry.photo.trashed == nil, seen.insert(id).inserted else { return nil }
                // One that isn't in it anymore was taken out here.
                return members.contains(id) || entry.sources[photo]?.albums.contains(item.id) != true ? id : nil
            }
            let here = album.photos.filter { seen.contains($0) && catalog.photos[$0]?.photo.trashed == nil }
            if there != here { check.differentAlbums.append(item.name) }
        }
    }
}
