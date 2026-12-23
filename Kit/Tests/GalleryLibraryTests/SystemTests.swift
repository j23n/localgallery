#if canImport(ImageIO) && canImport(AVFoundation)
import CoreGraphics
import Foundation
import GalleryModel
@testable import GalleryLibrary
import ImageIO
import SyncKit
import Testing
import UniformTypeIdentifiers
import Vision

/// What only a Mac or an iPhone has.
@Suite struct SystemTests {
    /// A JPEG on its side, with a date, a place and a camera.
    private func photo() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".jpg")
        let context = try #require(CGContext(data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: "2026:07:01 12:00:00", kCGImagePropertyExifOffsetTimeOriginal: "+02:00"]
        let tiff: [CFString: Any] = [kCGImagePropertyTIFFMake: "FUJIFILM", kCGImagePropertyTIFFModel: "X100V"]
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 33.5, kCGImagePropertyGPSLatitudeRef: "S",
                                    kCGImagePropertyGPSLongitude: 151.25, kCGImagePropertyGPSLongitudeRef: "E"]
        let all: [CFString: Any] = [kCGImagePropertyOrientation: 6, kCGImagePropertyExifDictionary: exif, kCGImagePropertyTIFFDictionary: tiff,
                                    kCGImagePropertyGPSDictionary: gps]
        CGImageDestinationAddImage(destination, image, all as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func readsAPhoto() async throws {
        let facts = try await SystemMediaReader().read(photo())
        #expect(facts.type == "image/jpeg" && facts.width == 2000 && facts.height == 3000 && facts.camera == "FUJIFILM X100V")
        #expect(facts.taken?.text == "2026-07-01T12:00:00+02:00")
        #expect(facts.place == Place(latitude: -33.5, longitude: 151.25))
        for (data, height) in [(facts.thumb, 400), (facts.preview, 2048)] {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.height == height)
        }
    }

    /// A label that Apple renamed would find nothing anymore.
    @Test func theClassifierHasEveryLabel() {
        let known = Set(ClassifyImageRequest().supportedIdentifiers)
        #expect(TagNames.names.keys.filter { !known.contains($0) }.sorted() == [])
    }

    /// The simulator can't run the classifier.
    #if !targetEnvironment(simulator)
    @Test func aBlankPictureHasNoAnimals() async throws {
        let facts = try await SystemMediaReader().read(photo())
        let tags = try await TagNames.tags(for: SystemTagger().labels(in: facts.preview))
        #expect(!tags.contains { $0.hasPrefix("Animals/") })
    }
    #endif

    @Test func keepsSecrets() throws {
        let secrets = KeychainSecrets(service: "com.j23n.localgallery.test." + UUID().uuidString)
        #expect(try secrets.read("a") == nil)
        try secrets.write("a", Data([1]))
        try secrets.write("a", Data([2]))
        #expect(try secrets.read("a") == Data([2]))
        try secrets.remove("a")
        #expect(try secrets.read("a") == nil)
        try secrets.remove("a")
    }
}
#endif
