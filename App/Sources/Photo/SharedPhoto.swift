import CoreTransferable
import Foundation
import GalleryModel
import SwiftUI
import UniformTypeIdentifiers

/// What other apps get when a photo is shared: the original file, or a JPEG
/// with the edit that is shown.
struct SharedPhoto: Transferable {
    let photo: Photo
    let library: any Library

    static var transferRepresentation: some TransferRepresentation {
        // Not just `.item`, or the Mac doesn't offer to add them to Photos.
        FileRepresentation(exportedContentType: .image) { SentTransferredFile(try await $0.file()) }
            .exportingCondition { $0.photo.kind == .image }
        FileRepresentation(exportedContentType: .movie) { SentTransferredFile(try await $0.file()) }
            .exportingCondition { $0.photo.kind == .video }
    }

    /// Without a picture, the Mac calls several photos "Plain Text".
    var preview: SharePreview<SharedThumb, Never> {
        SharePreview(photo.name, image: SharedThumb(photo: photo, library: library))
    }

    func file() async throws -> URL {
        // A finished picture from another app is a file of its own.
        guard let edit = photo.shown, edit.steps != nil else { return try await library.original(of: photo.id) }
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

/// The small picture of a photo in the share sheet.
struct SharedThumb: Transferable {
    let photo: Photo
    let library: any Library

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) {
            try await $0.library.picture(of: $0.photo.id, edit: $0.photo.shownEdit, size: .thumb)
        }
    }
}
