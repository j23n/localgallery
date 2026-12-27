import CoreTransferable
import Foundation
import GalleryModel
import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// What other apps get when a photo is shared: the original file, or a JPEG
/// with the edit that is shown.
struct SharedPhoto: Transferable {
    let photo: Photo
    let library: any Library

    /// Other apps ask for the very type of a file, and some for nothing else.
    /// An item that only says `.image` doesn't give them its JPEG.
    static var transferRepresentation: some TransferRepresentation {
        images
        movies
        // The rest, such as other RAW files. Not `.item`, or the Mac doesn't
        // offer to add them to Photos.
        representation(.image)
        representation(.movie)
    }

    @TransferRepresentationBuilder<SharedPhoto>
    private static var images: some TransferRepresentation<SharedPhoto> {
        representation(.jpeg)
        representation(.heic)
        representation(.heif)
        representation(.png)
        representation(.tiff)
        representation(.gif)
        representation(.webP)
        representation(dng)
    }

    @TransferRepresentationBuilder<SharedPhoto>
    private static var movies: some TransferRepresentation<SharedPhoto> {
        representation(.quickTimeMovie)
        representation(.mpeg4Movie)
    }

    /// What iPhones and many cameras write as RAW.
    private static let dng = UTType(importedAs: "com.adobe.raw-image", conformingTo: .rawImage)
    private static let types: Set<UTType> = [
        .jpeg, .heic, .heif, .png, .tiff, .gif, .webP, dng, .quickTimeMovie, .mpeg4Movie,
    ]

    private static func representation(_ type: UTType) -> some TransferRepresentation<SharedPhoto> {
        FileRepresentation(exportedContentType: type) { SentTransferredFile(try await $0.sent()) }
            .exportingCondition { $0.type == type }
    }

    /// The type of the file that ``file()`` makes.
    var type: UTType {
        let shown = photo.shown
        // An edit's steps end in a JPEG.
        if let shown, shown.steps != nil { return .jpeg }
        let ending = shown?.fileExtension ?? URL(filePath: photo.name).pathExtension
        let any: UTType = photo.kind == .image ? .image : .movie
        guard let type = UTType(filenameExtension: ending, conformingTo: any), Self.types.contains(type) else { return any }
        return type
    }

    /// The other app only says that it didn't get the file, not why.
    private func sent() async throws -> URL {
        do { return try await file() } catch {
            // Without its text, which can have the photo's name.
            let code = error as NSError
            Self.log.error("Couldn’t share a file: \(code.domain, privacy: .public) \(code.code)")
            throw error
        }
    }

    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "sharing")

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
