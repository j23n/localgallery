import CoreGraphics
import Foundation
import GalleryModel
import GalleryPeople
import ImageIO
import UniformTypeIdentifiers

/// The square around a face on the version of a photo that shows.
struct FacePart: Hashable, Sendable {
    let photo: EntityID
    let edit: EditID?
    let area: FaceArea
    /// The longest side of a whole picture in which the square is large enough.
    let longestSide: Int

    /// - Parameter hasText: whether a text covers its lower part.
    /// - Returns: nil when the version doesn't show the face, or nobody knows where.
    init?(_ photo: Photo, _ face: Face, hasText: Bool = false) {
        guard let frame = photo.frame, let shown = frame.shown(face.area) else { return nil }
        self.photo = photo.id
        edit = photo.shownEdit
        area = shown.portrait(aspect: frame.aspect, hasText: hasText)
        let needed = Double(FacePictures.side) / (area.width * min(1, frame.aspect))
        longestSide = min(PictureSize.preview.longestSide, max(FacePictures.side, Int(needed.rounded(.up))))
    }

    /// Nil too when the photo's preview isn't on this device yet.
    init?(ready photo: Photo, _ face: Face) {
        guard photo.onDevice.contains(.preview) else { return nil }
        self.init(photo, face)
    }

    /// A thumbnail does for a large face.
    var size: PictureSize { Double(longestSide) <= Double(PictureSize.thumb.longestSide) * 1.5 ? .thumb : .preview }

    /// What its picture is called on the shelf.
    var name: String {
        let place = [area.x, area.y, area.width, area.height].map { String(Int(($0 * 10000).rounded())) }
        return (["face", photo, edit ?? "", String(FacePictures.side)] + place).joined(separator: " ")
    }
}

/// Small pictures of faces. Cutting one out means decoding a large picture, so
/// each is made once and kept on the library's shelf.
@MainActor
final class FacePictures {
    /// The side of a picture in pixels.
    nonisolated static let side = 240

    private final class Entry {
        let bitmap: Bitmap
        init(_ bitmap: Bitmap) { self.bitmap = bitmap }
    }

    private final class Key: NSObject {
        let part: FacePart
        init(_ part: FacePart) { self.part = part }
        override var hash: Int { part.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.part == part }
    }

    private let library: any Library
    private let cache = NSCache<Key, Entry>()
    private var preparing: Task<Void, Never>?

    init(_ library: any Library) {
        self.library = library
        #if os(macOS)
            cache.totalCostLimit = 120_000_000
        #else
            cache.totalCostLimit = 60_000_000
        #endif
    }

    func cached(_ part: FacePart) -> Bitmap? { cache.object(forKey: Key(part))?.bitmap }

    func bitmap(_ part: FacePart) async throws -> Bitmap {
        if let bitmap = cached(part) { return bitmap }
        let bitmap = try await Self.load(part, from: library)
        cache.setObject(Entry(bitmap), forKey: Key(part), cost: bitmap.image.bytesPerRow * bitmap.image.height)
        return bitmap
    }

    /// A blurry one, for while the photo's preview isn't on this device.
    func sketch(_ part: FacePart) async throws -> Bitmap { try await Self.cut(part, from: .thumb, of: library) }

    private nonisolated static func load(_ part: FacePart, from library: any Library) async throws -> Bitmap {
        if let kept = library.shelf?.picture(part.name), let bitmap = Bitmap.decode(kept, longestSide: side) {
            return bitmap
        }
        try Task.checkCancellation()
        let bitmap = try await cut(part, from: part.size, of: library)
        // Without a place on the disk, it's made again the next time.
        if let shelf = library.shelf, let data = jpeg(bitmap) { try? shelf.keep(data, as: part.name) }
        return bitmap
    }

    private nonisolated static func cut(_ part: FacePart, from size: PictureSize, of library: any Library) async throws
        -> Bitmap
    {
        let data = try await library.picture(of: part.photo, edit: part.edit, size: size)
        // The person may have scrolled on.
        try Task.checkCancellation()
        guard let whole = Bitmap.decode(data, longestSide: min(part.longestSide, size.longestSide)),
            let bitmap = whole.square(part.area, side: side)
        else { throw LibraryError.failed("This picture can’t be read.") }
        return bitmap
    }

    /// The picture for someone in the People app.
    nonisolated static func portrait(_ portrait: EntryPortrait, from library: any Library) async throws -> Data {
        let data = try await library.picture(of: portrait.photo, edit: portrait.edit, size: .preview)
        try Task.checkCancellation()
        guard let whole = Bitmap.decode(data, longestSide: PictureSize.preview.longestSide) else {
            throw LibraryError.failed("This picture can’t be read.")
        }
        // Not larger than it is there.
        let wide = portrait.area.width * Double(whole.image.width)
        let high = portrait.area.height * Double(whole.image.height)
        let side = min(512, Int(min(wide, high)))
        guard side > 0, let square = whole.square(portrait.area, side: side), let picture = jpeg(square) else {
            throw LibraryError.failed("This picture can’t be read.")
        }
        return picture
    }

    private nonisolated static func jpeg(_ bitmap: Bitmap) -> Data? {
        let data = NSMutableData()
        guard
            let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            file, bitmap.image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    // MARK: Ahead of time

    /// Makes the pictures of the faces that the app will ask about, and deletes
    /// those that no photo needs anymore. The next call takes its place.
    func prepare(_ state: LibraryState) {
        guard let shelf = library.shelf else { return }
        let library = library
        let before = preparing
        before?.cancel()
        preparing = Task.detached(priority: .utility) {
            await before?.value
            // Sync changes many photos in a row.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await Self.make(Self.asked(in: state), from: library, atOnce: 2)
            guard !Task.isCancelled else { return }
            try? shelf.keepOnly(Self.names(in: state))
        }
    }

    /// Makes the pictures of these faces now, because the person looks at them.
    func prepare(_ parts: [FacePart]) async {
        await Self.make(parts, from: library, atOnce: 4)
    }

    /// - Parameter count: how many it makes at the same time.
    nonisolated static func make(_ parts: [FacePart], from library: any Library, atOnce count: Int) async {
        guard let shelf = library.shelf else { return }
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for part in parts where !shelf.has(part.name) {
                if running == count {
                    await group.next()
                    running -= 1
                }
                guard !Task.isCancelled, !needsRest else { break }
                group.addTask { _ = try? await load(part, from: library) }
                running += 1
            }
        }
    }

    /// The faces without a name and those to check, on photos whose preview is here.
    nonisolated static func asked(in state: LibraryState) -> [FacePart] {
        let photos = Dictionary(state.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let unnamed = state.faceGroups.flatMap(\.faces).compactMap { face in
            photos[face.photo].flatMap { photo in photo.faces.first { $0.id == face.face }.map { (photo, $0) } }
        }
        let guessed = state.photos.flatMap { photo in photo.faces.filter(\.isGuess).map { (photo, $0) } }
        return (unnamed + guessed).filter { $0.0.trashed == nil }.compactMap { FacePart(ready: $0, $1) }
    }

    /// What every picture is called that a photo in the library may still need.
    nonisolated static func names(in state: LibraryState) -> Set<String> {
        var names: Set<String> = []
        for photo in state.photos {
            for face in photo.faces {
                for hasText in [false, true] {
                    if let part = FacePart(photo, face, hasText: hasText) { names.insert(part.name) }
                }
            }
        }
        return names
    }

    /// Whether the device is hot or saves power.
    private nonisolated static var needsRest: Bool {
        let process = ProcessInfo.processInfo
        return process.isLowPowerModeEnabled || process.thermalState == .serious || process.thermalState == .critical
    }
}

extension Bitmap {
    /// Cuts out a part and draws it as a square, without holding on to the rest.
    func square(_ part: FaceArea, side: Int) -> Bitmap? {
        let width = Double(image.width)
        let height = Double(image.height)
        let place = CGRect(
            x: part.x * width, y: part.y * height, width: part.width * width, height: part.height * height)
        guard let cut = image.cropping(to: place.integral), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(cut, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage().map { Bitmap(image: $0) }
    }
}
