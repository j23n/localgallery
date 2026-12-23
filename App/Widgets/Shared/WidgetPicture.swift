import CoreGraphics
import Foundation
import GalleryWidgets
import ImageIO
import UniformTypeIdentifiers

/// Makes the pictures for widgets, without what a file says about a photo.
enum WidgetPicture {
    /// Enough for the largest widget, also for one that's wide and cuts much
    /// off a tall photo.
    static let longestSide = 1400

    /// For the app: a smaller copy.
    static func copy(of data: Data) -> Data? {
        autoreleasepool { decode(data, longestSide: longestSide).flatMap(encode) }
    }

    /// For a widget: the part of the picture that fills it.
    static func cropped(_ data: Data, toFill size: CGSize) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = facts[kCGImagePropertyPixelWidth] as? Int,
                let height = facts[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            let crop = WidgetCrop(picture: (width, height), widget: (size.width * scale, size.height * scale))
            return decode(source, longestSide: crop.longestSide)?
                .cropping(to: CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height))
                .flatMap(encode)
        }
    }

    static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    #if os(macOS)
        private static let scale = 2.0
    #else
        private static let scale = 3.0
    #endif

    private static func decode(_ data: Data, longestSide: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { decode($0, longestSide: longestSide) }
    }

    private static func decode(_ source: CGImageSource, longestSide: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
