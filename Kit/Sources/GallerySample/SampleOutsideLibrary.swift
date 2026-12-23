import Foundation
import GalleryModel

/// Stands in for Apple Photos, with the drawn photos and albums of the sample
/// library.
public struct SampleOutsideLibrary: OutsideLibrary {
    private let content = SampleContent.drawn()

    public init() {}

    public func contents(report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> OutsideContents {
        let photos = content.state.photos
        report(photos.count, photos.count)
        return OutsideContents(
            photos: photos.map { photo in
                var files = [OutsideFile(.original, name: photo.name, bytes: photo.originalBytes)]
                if photo.edits.contains(where: { $0.steps == nil }) {
                    files.append(OutsideFile(.edited, name: "FullSizeRender.jpg", bytes: 2_100_000))
                }
                return OutsidePhoto(
                    id: photo.id, name: photo.name, taken: photo.taken?.date, offset: photo.taken?.offset,
                    added: photo.added, place: photo.place, caption: photo.caption, tags: photo.tags,
                    isFavorite: photo.isFavorite, isHidden: photo.isHidden, files: files)
            },
            albums: content.state.albums.map {
                OutsideAlbum(
                    id: $0.id, name: $0.name, kind: $0.kind, parent: $0.parent, cover: $0.cover, photos: $0.photos)
            }, otherAlbums: 3)
    }

    public func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {
        // Slow enough to see how far it is.
        try await Task.sleep(for: .milliseconds(300))
        guard case .drawn(let name) = content.pictures[photo.id] else { throw LibraryError.notFound }
        try SampleContent.picture(named: name).write(to: url)
    }
}

extension SampleLibrary {
    public nonisolated func importPhotos(
        _ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?
    ) -> AsyncThrowingStream<OutsideProgress, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let photos = contents.photos(in: album), known = await self.imported(from: contents)
                    var progress = OutsideProgress(
                        total: photos.count, totalBytes: photos.reduce(0) { $0 + $1.bytes })
                    continuation.yield(progress)
                    for photo in photos {
                        if !known.contains(photo.id), let file = photo.file(.original) {
                            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                            defer { try? FileManager.default.removeItem(at: url) }
                            try await outside.copy(file, of: photo, to: url)
                            await self.take(photo, try Data(contentsOf: url))
                            progress.added += 1
                        }
                        progress.done += 1
                        progress.doneBytes += photo.bytes
                        progress.date = photo.taken
                        continuation.yield(progress)
                    }
                    await self.take(contents.albums(for: album))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public nonisolated func check(_ contents: OutsideContents) -> AsyncThrowingStream<OutsideCheck, any Error> {
        AsyncThrowingStream { continuation in
            Task {
                let known = await self.imported(from: contents)
                var check = OutsideCheck(done: contents.photos.count, total: contents.photos.count)
                check.good = known.count
                check.missing = contents.photos.filter { !known.contains($0.id) }.map(\.name)
                check.albums = contents.albums.filter { $0.kind == .album }.count
                continuation.yield(check)
                continuation.finish()
            }
        }
    }
}

extension OutsideContents {
    /// An album with the folders around it, or all of them.
    fileprivate func albums(for album: OutsideAlbum.ID?) -> [OutsideAlbum] {
        guard let album else { return albums }
        var wanted: Set<OutsideAlbum.ID> = []
        var next: OutsideAlbum.ID? = album
        while let id = next, wanted.insert(id).inserted { next = albums.first { $0.id == id }?.parent }
        return albums.filter { wanted.contains($0.id) }
    }
}
