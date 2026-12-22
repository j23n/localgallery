import CoreTransferable
import Foundation
import GalleryModel
import UniformTypeIdentifiers

/// What other apps get when a photo is shared: the original file, or a JPEG
/// with the edit that is shown.
struct SharedPhoto: Transferable {
    let photo: Photo
    let library: any Library

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .item) { SentTransferredFile(try await $0.file()) }
    }

    func file() async throws -> URL {
        guard let edit = photo.shown else { return try await library.original(of: photo.id) }
        let data: Data
        if let steps = edit.steps, edit.base == nil {
            let original = try await library.original(of: photo.id)
            let base = try Data(contentsOf: original)
            await library.release(original)
            data = try await Renderer.jpeg(base, steps, max(photo.width, photo.height, PictureSize.preview.longestSide))
        } else {
            data = try await library.picture(of: photo.id, edit: edit.id, size: .preview)
        }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = URL(filePath: photo.name).deletingPathExtension().lastPathComponent
        let file = folder.appending(path: "\(name) edited.jpg")
        try data.write(to: file)
        return file
    }
}
