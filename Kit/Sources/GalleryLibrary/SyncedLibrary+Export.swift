import Foundation
import GalleryModel
import SyncKit

extension SyncedLibrary {
    public nonisolated func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<ExportProgress, any Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    try await self.copyOut(selection, to: folder) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Not on the actor, so that a slow disk doesn't hold up the library.
    private nonisolated func copyOut(_ selection: ExportSelection, to folder: URL, report: @escaping @Sendable (ExportProgress) -> Void) async throws {
        let borrowed = Borrowed()
        let exporter = Exporter(state: broadcast.current ?? LibraryState(), now: configuration.now()) { photo in
            // Before the next photo, so that a whole library fits through a small device.
            await self.giveBack(borrowed)
            return try await self.files(of: photo, borrowed)
        }
        do { try await exporter.export(selection, to: folder, report: report) } catch {
            await giveBack(borrowed)
            throw error
        }
        await giveBack(borrowed)
    }

    private func files(of photo: Photo, _ borrowed: Borrowed) throws -> [ExportFile] {
        let entry = try entry(photo.id)
        guard let original = entry.blobs["original"] else { throw LibraryError.notFound }
        func file(_ part: ExportFile.Part, _ blob: BlobReference) -> ExportFile {
            ExportFile(part) { url in
                try await self.borrow(blob, of: photo.id, borrowed)
                try await self.engine.export(blob, to: url)
            }
        }
        var files = [file(.original, original)]
        if let live = entry.blobs["live"] { files.append(file(.companion(fileExtension: "mov"), live)) }
        if let raw = entry.blobs["raw"] {
            let known = entry.rawName.map { URL(fileURLWithPath: "/" + $0).pathExtension } ?? ""
            files.append(file(.companion(fileExtension: known.isEmpty ? "dng" : known), raw))
        }
        guard let shown = entry.photo.shown else { return files }
        if let steps = shown.steps {
            guard let base = entry.blobs[shown.base.map { "render." + $0 } ?? "original"] else { throw LibraryError.notFound }
            let side = max(photo.width, photo.height, PictureSize.preview.longestSide)
            files.append(ExportFile(.edited(fileExtension: "jpg")) { url in
                try await self.borrow(base, of: photo.id, borrowed)
                try await self.configuration.renderer(self.engine.read(base), steps, side).write(to: url)
            })
        } else if let render = entry.blobs["render." + shown.id] {
            files.append(file(.edited(fileExtension: entry.finished[shown.id] ?? (photo.kind == .video ? "mov" : "jpg")), render))
            if let live = entry.blobs["live." + shown.id] { files.append(file(.edited(fileExtension: "mov"), live)) }
        }
        return files
    }

    // MARK: Originals that aren't kept here

    /// What an export fetched and this device doesn't keep.
    private actor Borrowed {
        private var blobs: [(blob: BlobReference, photo: String)] = []
        func add(_ blob: BlobReference, of photo: String) { blobs.append((blob, photo)) }
        func take() -> [(blob: BlobReference, photo: String)] {
            defer { blobs = [] }
            return blobs
        }
    }

    private func borrow(_ blob: BlobReference, of photo: String, _ borrowed: Borrowed) async throws {
        guard !engine.isOnDevice(blob) else { return }
        try await fetch(blob, of: photo)
        if !configuration.keepsOriginals { await borrowed.add(blob, of: photo) }
    }

    private func giveBack(_ borrowed: Borrowed) async {
        let blobs = await borrowed.take()
        guard !blobs.isEmpty else { return }
        for (blob, _) in blobs { _ = try? await engine.evict(blob) }
        try? await refresh(Set(blobs.map(\.photo)).compactMap { DocumentID($0) })
    }
}
