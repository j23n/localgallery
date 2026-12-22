import CoreGraphics
import Foundation
import GalleryModel
import ImageIO

/// A decoded picture. A CGImage never changes, so it can go between threads.
struct Bitmap: @unchecked Sendable, Equatable {
    let image: CGImage

    static func == (a: Bitmap, b: Bitmap) -> Bool { a.image === b.image }

    /// Decodes right away, at most this large, the right way up.
    static func decode(_ data: Data, longestSide: Int) -> Bitmap? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { Bitmap(image: $0) }
    }
}

/// Which picture to show.
struct PictureKey: Hashable, Sendable {
    var photo: EntityID
    var edit: EditID?
    var size: PictureSize

    init(_ photo: EntityID, edit: EditID?, size: PictureSize) {
        self.photo = photo
        self.edit = edit
        self.size = size
    }

    init(_ photo: Photo, size: PictureSize) { self.init(photo.id, edit: photo.shownEdit, size: size) }
}

/// Decoded pictures in memory, dropped when memory gets short.
@MainActor
final class PictureCache {
    private final class Entry {
        let bitmap: Bitmap
        init(_ bitmap: Bitmap) { self.bitmap = bitmap }
    }

    private final class Key: NSObject {
        let key: PictureKey
        init(_ key: PictureKey) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.key == key }
    }

    private let library: any Library
    private let entries = NSCache<Key, Entry>()

    init(_ library: any Library) {
        self.library = library
        entries.totalCostLimit = 300_000_000
    }

    func cached(_ key: PictureKey) -> Bitmap? { entries.object(forKey: Key(key))?.bitmap }

    func bitmap(_ key: PictureKey) async throws -> Bitmap {
        if let bitmap = cached(key) { return bitmap }
        let bitmap = try await Self.load(key, from: library)
        entries.setObject(Entry(bitmap), forKey: Key(key), cost: bitmap.image.bytesPerRow * bitmap.image.height)
        return bitmap
    }

    private nonisolated static func load(_ key: PictureKey, from library: any Library) async throws -> Bitmap {
        let data = try await library.picture(of: key.photo, edit: key.edit, size: key.size)
        try Task.checkCancellation()
        guard let bitmap = Bitmap.decode(data, longestSide: key.size.longestSide) else {
            throw LibraryError.failed("This picture can’t be read.")
        }
        return bitmap
    }
}
