import Foundation

/// The library of another photo app, such as Apple Photos. An import reads it
/// and never changes it.
public protocol OutsideLibrary: Sendable {
    /// Reads what's in it, without any files. Throws `LibraryError.failed`
    /// with a sentence when that isn't allowed.
    func contents(report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> OutsideContents

    /// Copies one of a photo's files. There's none at the URL yet. Throws
    /// `LibraryError.notReachable` for one that can't be downloaded now.
    func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws
}

/// What an outside library has.
public struct OutsideContents: Hashable, Sendable {
    /// Newest first.
    public var photos: [OutsidePhoto]
    /// Folders come before what's in them.
    public var albums: [OutsideAlbum]
    /// Albums that an import leaves out, because they're shared or make
    /// themselves from rules.
    public var otherAlbums: Int

    public init(photos: [OutsidePhoto] = [], albums: [OutsideAlbum] = [], otherAlbums: Int = 0) {
        self.photos = photos
        self.albums = albums
        self.otherAlbums = otherAlbums
    }

    /// The photos to import: all of them, or an album's.
    public func photos(in album: OutsideAlbum.ID?) -> [OutsidePhoto] {
        guard let album else { return photos }
        let wanted = Set(albums.first { $0.id == album }?.photos ?? [])
        return photos.filter { wanted.contains($0.id) }
    }
}

public struct OutsidePhoto: Identifiable, Hashable, Sendable {
    /// The other app's name for it.
    public let id: String
    /// The original file's name.
    public var name: String
    public var kind: Photo.Kind
    public var taken: Date?
    /// Seconds from UTC, when the other app knows the time zone.
    public var offset: Int?
    public var added: Date?
    public var place: Place?
    public var caption: String?
    public var tags: [String]
    public var isFavorite: Bool
    public var isHidden: Bool
    public var burst: String?
    /// False for the frames of a burst that don't show.
    public var isPick: Bool
    /// When it was edited last.
    public var edited: Date?
    public var files: [OutsideFile]

    public init(
        id: String, name: String, kind: Photo.Kind = .image, taken: Date? = nil, offset: Int? = nil, added: Date? = nil,
        place: Place? = nil, caption: String? = nil, tags: [String] = [], isFavorite: Bool = false,
        isHidden: Bool = false, burst: String? = nil, isPick: Bool = true, edited: Date? = nil,
        files: [OutsideFile] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.taken = taken
        self.offset = offset
        self.added = added
        self.place = place
        self.caption = caption
        self.tags = tags
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.burst = burst
        self.isPick = isPick
        self.edited = edited
        self.files = files
    }

    public func file(_ part: OutsideFile.Part) -> OutsideFile? { files.first { $0.part == part } }

    /// Whether there's a finished picture of an edit.
    public var isEdited: Bool { file(.edited) != nil }

    /// The size of its files, as far as it's known.
    public var bytes: Int64 { files.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// One of the files that belong to a photo.
public struct OutsideFile: Hashable, Sendable {
    public enum Part: String, Hashable, Sendable, CaseIterable {
        case original
        /// The RAW file beside a picture.
        case raw
        /// A Live Photo's video.
        case live
        /// The finished picture or video with the edits.
        case edited
        /// A Live Photo's video with the edits.
        case editedLive
        /// How the other app made the edit. It only says which edit it is.
        case recipe
    }

    public var part: Part
    /// With the extension that says what kind of file it is.
    public var name: String
    /// Nil when the other app doesn't say.
    public var bytes: Int64?

    public init(_ part: Part, name: String, bytes: Int64? = nil) {
        self.part = part
        self.name = name
        self.bytes = bytes
    }
}

public struct OutsideAlbum: Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: Album.Kind
    /// The folder it's in.
    public var parent: String?
    public var cover: OutsidePhoto.ID?
    /// In the album's order.
    public var photos: [OutsidePhoto.ID]

    public init(
        id: String, name: String, kind: Album.Kind = .album, parent: String? = nil, cover: OutsidePhoto.ID? = nil,
        photos: [OutsidePhoto.ID] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parent = parent
        self.cover = cover
        self.photos = photos
    }
}

/// How far an import from an outside library is.
public struct OutsideProgress: Hashable, Sendable {
    public var done: Int
    public var total: Int
    public var doneBytes: Int64
    public var totalBytes: Int64
    /// When the photo was taken that was copied last.
    public var date: Date?
    /// Photos that are new here.
    public var added: Int
    /// Photos that an earlier import brought and that changed in the other app
    /// since.
    public var updated: Int
    /// Photos whose original was here already: from a file or another
    /// Mac, or because the other app has it more than once.
    public var matched: Int
    /// Photos that were deleted here, so they stay away.
    public var deleted: Int
    /// Photos with something that's different in both apps. What it is here stays.
    public var kept: [String]
    public var failed: [ImportProgress.Failure]
    /// The same photos by their IDs in the other app.
    public var failedPhotos: Set<OutsidePhoto.ID>

    public init(done: Int = 0, total: Int = 0, doneBytes: Int64 = 0, totalBytes: Int64 = 0, date: Date? = nil) {
        self.done = done
        self.total = total
        self.doneBytes = doneBytes
        self.totalBytes = totalBytes
        self.date = date
        added = 0
        updated = 0
        matched = 0
        deleted = 0
        kept = []
        failed = []
        failedPhotos = []
    }
}

/// What comparing the library with an outside one found.
public struct OutsideCheck: Hashable, Sendable {
    public var done: Int
    public var total: Int
    /// Photos that are here, with every file read back.
    public var good: Int
    /// Photos that aren't here.
    public var missing: [String]
    /// Photos with a file that can't be read back as it was copied.
    public var damaged: [String]
    /// Photos that are in Recently Deleted here.
    public var deleted: Int
    /// Photos that are here and no longer there.
    public var gone: Int
    public var albums: Int
    /// Albums with other photos here, or in another order.
    public var differentAlbums: [String]

    public init(done: Int = 0, total: Int = 0) {
        self.done = done
        self.total = total
        good = 0
        missing = []
        damaged = []
        deleted = 0
        gone = 0
        albums = 0
        differentAlbums = []
    }

    public var isComplete: Bool { done == total && missing.isEmpty && damaged.isEmpty && differentAlbums.isEmpty }
}
