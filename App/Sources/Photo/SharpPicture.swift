import Foundation
import GalleryModel

/// The pixels of a photo's original, for someone who zooms in. The preview has
/// only 2048 on its longest side.
enum SharpPicture {
    /// More would take too much memory on an iPhone.
    static let longestSide = 6144

    /// Fetches the original when it isn't on this device.
    /// - Returns: Nil when the preview is all there is to show: for a video, a
    ///   small photo, or an edit of another app's finished picture.
    static func load(_ photo: Photo, from library: any Library) async throws -> Bitmap? {
        guard photo.kind == .image, max(photo.width, photo.height) > PictureSize.preview.longestSide,
            photo.shown?.steps == nil || photo.shown?.base == nil
        else { return nil }
        let file = try await library.original(of: photo.id)
        let bitmap = await draw(file, steps: photo.shown?.steps)
        await library.release(file)
        return bitmap
    }

    @concurrent static func draw(_ file: URL, steps: EditSteps?) async -> Bitmap? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let steps else { return Bitmap.decode(data, longestSide: longestSide) }
        return Renderer.image(from: data).flatMap { Renderer.bitmap(steps, of: $0, longestSide: longestSide) }
    }
}
