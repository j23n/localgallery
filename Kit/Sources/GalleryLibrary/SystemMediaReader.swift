#if canImport(ImageIO) && canImport(AVFoundation)
import AVFoundation
import Foundation
import GalleryModel
import ImageIO
import UniformTypeIdentifiers

/// Reads photos with ImageIO, which knows RAW files too, and videos with
/// AVFoundation.
public struct SystemMediaReader: MediaReader {
    public init() {}

    public func read(_ file: URL) async throws -> MediaFacts {
        guard let type = UTType(filenameExtension: file.pathExtension.lowercased()) else { throw LibraryError.failed("This kind of file isn’t supported.") }
        return try await type.conforms(to: .audiovisualContent) ? video(file, type) : image(file, type)
    }

    // MARK: Photos

    private func image(_ file: URL, _ type: UTType) throws -> MediaFacts {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let all = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
              var width = all[kCGImagePropertyPixelWidth] as? Int, var height = all[kCGImagePropertyPixelHeight] as? Int else {
            throw LibraryError.failed("The file can’t be read as a photo.")
        }
        // Orientations 5 to 8 are on their side.
        if let orientation = all[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = all[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let taken = (exif[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
            ExifText.date($0, offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String)
        }
        return MediaFacts(
            type: type.preferredMIMEType ?? "image/" + file.pathExtension.lowercased(), width: width, height: height,
            camera: ExifText.camera(make: tiff[kCGImagePropertyTIFFMake] as? String, model: tiff[kCGImagePropertyTIFFModel] as? String),
            taken: taken, place: Self.place(gps),
            thumb: try Self.picture(source, .thumb), preview: try Self.picture(source, .preview))
    }

    private static func place(_ gps: [CFString: Any]) -> Place? {
        guard let latitude = gps[kCGImagePropertyGPSLatitude] as? Double, let longitude = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        let south = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S", west = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W"
        return ExifText.place(latitude: south ? -latitude : latitude, longitude: west ? -longitude : longitude)
    }

    private static func picture(_ source: CGImageSource, _ size: PictureSize) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size.longestSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary) else {
            throw LibraryError.failed("The file can’t be read as a photo.")
        }
        return try jpeg(image)
    }

    private static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw LibraryError.failed("The picture can’t be made.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw LibraryError.failed("The picture can’t be made.") }
        return data as Data
    }

    // MARK: Videos

    private func video(_ file: URL, _ type: UTType) async throws -> MediaFacts {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LibraryError.failed("The file can’t be read as a video.") }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let turned = CGRect(origin: .zero, size: size).applying(transform)
        let (duration, metadata) = try await asset.load(.duration, .metadata)
        func text(_ identifier: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first else { return nil }
            return try? await item.load(.stringValue)
        }
        let date = await text(.quickTimeMetadataCreationDate), place = await text(.quickTimeMetadataLocationISO6709)
        let make = await text(.quickTimeMetadataMake), model = await text(.quickTimeMetadataModel)
        let seconds = duration.seconds
        return MediaFacts(
            type: type.preferredMIMEType ?? "video/quicktime", width: Int(abs(turned.width).rounded()), height: Int(abs(turned.height).rounded()),
            duration: seconds.isFinite ? (seconds * 100).rounded() / 100 : nil, camera: ExifText.camera(make: make, model: model),
            taken: date.flatMap(ExifText.quickTimeDate), place: place.flatMap(ExifText.place),
            thumb: try await Self.frame(asset, .thumb), preview: try await Self.frame(asset, .preview))
    }

    private static func frame(_ asset: AVURLAsset, _ size: PictureSize) async throws -> Data {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size.longestSide, height: size.longestSide)
        return try jpeg(await generator.image(at: .zero).image)
    }
}
#endif
