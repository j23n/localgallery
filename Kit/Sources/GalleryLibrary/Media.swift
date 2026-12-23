import Foundation
import GalleryModel

/// What a file says about itself, and the pictures made from it.
public struct MediaFacts: Sendable {
    /// Its media type, such as `image/heic`.
    public var type: String
    public var width: Int
    public var height: Int
    public var duration: Double?
    public var camera: String?
    public var taken: CaptureDate?
    public var place: Place?
    public var caption: String?
    /// JPEGs with the longest side of `PictureSize`.
    public var thumb: Data
    public var preview: Data

    public init(type: String, width: Int, height: Int, duration: Double? = nil, camera: String? = nil, taken: CaptureDate? = nil,
                place: Place? = nil, caption: String? = nil, thumb: Data, preview: Data) {
        self.type = type
        self.width = width
        self.height = height
        self.duration = duration
        self.camera = camera
        self.taken = taken
        self.place = place
        self.caption = caption
        self.thumb = thumb
        self.preview = preview
    }
}

/// Reads a photo or video. The app uses `SystemMediaReader`.
public protocol MediaReader: Sendable {
    func read(_ file: URL) async throws -> MediaFacts
}

/// The files to import, grouped into photos.
struct ImportItem: Hashable, Sendable {
    var original: URL
    /// A Live Photo's video.
    var live: URL?
    var raw: URL?
    var sidecar: URL?

    static let images: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "gif", "webp", "avif", "bmp"]
    static let raws: Set<String> = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "x3f"]
    static let videos: Set<String> = ["mov", "mp4", "m4v"]

    /// Finds photos and videos in files and folders, in the order of their
    /// names. Files that share a name in one folder belong together: a picture
    /// with its RAW file, a Live Photo's video and an `.xmp` file.
    static func find(in urls: [URL]) -> [ImportItem] {
        var files: [URL] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
                files.append(url)
                continue
            }
            guard isFolder.boolValue else {
                files.append(url)
                // The app can read a sidecar only when it may read the folder.
                files += sidecars(of: url).filter { FileManager.default.fileExists(atPath: $0.path) }
                continue
            }
            let paths = (FileManager.default.enumerator(atPath: url.path)?.allObjects as? [String]) ?? []
            files += paths.filter { path in !path.split(separator: "/").contains { $0.hasPrefix(".") } }.map { url.appendingPathComponent($0) }
        }
        var groups: [String: [URL]] = [:]
        for file in Set(files) { groups[stem(file), default: []].append(file) }
        var result: [ImportItem] = []
        for (_, group) in groups {
            func of(_ kinds: Set<String>) -> [URL] { group.filter { kinds.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path } }
            let images = of(images), raws = of(raws), videos = of(videos), sidecar = of(["xmp"])
            func sidecarFor(_ url: URL) -> URL? { sidecar.first { $0.deletingPathExtension().lastPathComponent == url.lastPathComponent } ?? sidecar.first }
            if images.count == 1, let image = images.first {
                result.append(ImportItem(original: image, live: videos.first { $0.pathExtension.lowercased() == "mov" }, raw: raws.first, sidecar: sidecarFor(image)))
                result += videos.filter { $0.pathExtension.lowercased() != "mov" }.map { ImportItem(original: $0, sidecar: sidecarFor($0)) }
            } else {
                result += (images + raws + videos).map { ImportItem(original: $0, sidecar: sidecarFor($0)) }
            }
        }
        return result.sorted { $0.original.path < $1.original.path }
    }

    private static func sidecars(of url: URL) -> [URL] { [url.appendingPathExtension("xmp"), url.deletingPathExtension().appendingPathExtension("xmp")] }

    /// The path without the file's extension, and without the picture's in
    /// `IMG_1.HEIC.xmp`.
    private static func stem(_ url: URL) -> String {
        let base = url.deletingPathExtension()
        let isSidecar = url.pathExtension.lowercased() == "xmp" && (images.union(raws).union(videos)).contains(base.pathExtension.lowercased())
        return (isSidecar ? base.deletingPathExtension() : base).path
    }
}
