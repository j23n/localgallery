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
    /// One for each size, so that paging through large photos leaves the
    /// grid's small ones.
    private let thumbs = NSCache<Key, Entry>()
    private let previews = NSCache<Key, Entry>()

    /// The bytes of the pictures in each. What has been on the screen takes
    /// about three times as much, because the system keeps copies of its own.
    #if os(macOS)
        private static let limit = 120_000_000
    #else
        private static let limit = 60_000_000
    #endif

    init(_ library: any Library) {
        self.library = library
        thumbs.totalCostLimit = Self.limit
        previews.totalCostLimit = Self.limit
    }

    private func entries(_ size: PictureSize) -> NSCache<Key, Entry> { size == .thumb ? thumbs : previews }

    func cached(_ key: PictureKey) -> Bitmap? { entries(key.size).object(forKey: Key(key))?.bitmap }

    func bitmap(_ key: PictureKey) async throws -> Bitmap {
        if let bitmap = cached(key) { return bitmap }
        let bitmap = try await Self.load(key, from: library)
        let bytes = bitmap.image.bytesPerRow * bitmap.image.height
        entries(key.size).setObject(Entry(bitmap), forKey: Key(key), cost: bytes)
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
