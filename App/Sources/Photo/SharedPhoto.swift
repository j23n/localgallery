import Foundation
import GalleryModel

/// What other apps get when a photo is shared: the original file, or a JPEG
/// with the edit that is shown.
struct SharedPhoto: Sendable {
    let photo: Photo
    let library: any Library

    /// Whether the app makes the file. That takes much memory, so it shouldn't
    /// make several at once.
    var isMade: Bool { photo.shown?.steps != nil }

    /// Fetches the original first when it isn't on this device. Call
    /// ``release(_:_:)`` when done with the file.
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

    static func release(_ file: URL, _ library: any Library) async {
        await library.release(file)
        // One that ``file()`` made is in a folder of its own too.
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}
