import Foundation

/// `photo:<UUID>`, `album:<UUID>` or `person:<UUID>`.
public typealias EntityID = String
public typealias EditID = String

/// One photo or video with everything the screens show of it. Its pictures
/// come from `Library.picture(of:edit:size:)`.
public struct Photo: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable { case image, video }

    public let id: EntityID
    /// The file's name, such as `IMG_4821.HEIC`.
    public var name: String
    public var kind: Kind
    public var width: Int
    public var height: Int
    /// Seconds, for a video.
    public var duration: Double?
    public var camera: String?
    public var originalBytes: Int64
    public var added: Date

    public var taken: CaptureDate?
    public var place: Place?
    public var placeOrigin: PlaceOrigin
    public var caption: String
    public var isFavorite: Bool
    public var isHidden: Bool
    /// When it went to Recently Deleted.
    public var trashed: Date?
    public var tags: [String]
    /// Those of `tags` that the app found and nobody confirmed.
    public var foundTags: Set<String>
    /// The people in it, whether or not a face of theirs is marked.
    public var people: [EntityID]
    public var faces: [Face]

    /// Every kept version, oldest first.
    public var edits: [PhotoEdit]
    /// The version to show; nil shows the original.
    public var shownEdit: EditID?

    /// Shared by the frames of one burst.
    public var burst: String?
    /// False for the frames of a burst that the grid leaves out.
    public var isPick: Bool
    /// Whether the original is a Live Photo.
    public var isLive: Bool
    public var hasRaw: Bool
    public var onDevice: PictureSizes

    public init(
        id: EntityID, name: String, kind: Kind = .image, width: Int, height: Int, duration: Double? = nil,
        camera: String? = nil, originalBytes: Int64 = 0, added: Date, taken: CaptureDate? = nil, place: Place? = nil,
        placeOrigin: PlaceOrigin = .file, caption: String = "", isFavorite: Bool = false, isHidden: Bool = false, trashed: Date? = nil,
        tags: [String] = [], foundTags: Set<String> = [], people: [EntityID] = [], faces: [Face] = [], edits: [PhotoEdit] = [], shownEdit: EditID? = nil,
        burst: String? = nil, isPick: Bool = true, isLive: Bool = false, hasRaw: Bool = false,
        onDevice: PictureSizes = .all
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.width = width
        self.height = height
        self.duration = duration
        self.camera = camera
        self.originalBytes = originalBytes
        self.added = added
        self.taken = taken
        self.place = place
        self.placeOrigin = placeOrigin
        self.caption = caption
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.trashed = trashed
        self.tags = tags
        self.foundTags = foundTags
        self.people = people
        self.faces = faces
        self.edits = edits
        self.shownEdit = shownEdit
        self.burst = burst
        self.isPick = isPick
        self.isLive = isLive
        self.hasRaw = hasRaw
        self.onDevice = onDevice
    }

    /// The date to sort by. A photo without a date counts from when it was added.
    public var sortDate: Date { taken?.date ?? added }

    public var shown: PhotoEdit? { edits.first { $0.id == shownEdit } }

    /// Whether there's a video that looks like the version that is shown. The
    /// original's doesn't have an edit's steps.
    public var playsLive: Bool { shown.map { $0.steps == nil && $0.isLive } ?? isLive }
}

/// When a photo was taken, with the offset from UTC of the place it was taken in.
public struct CaptureDate: Hashable, Codable, Sendable {
    public var date: Date
    /// Seconds from UTC.
    public var offset: Int

    public init(date: Date, offset: Int) {
        self.date = date
        self.offset = offset
    }

    public var timeZone: TimeZone { TimeZone(secondsFromGMT: offset) ?? .gmt }
}

public struct Place: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Where a photo's place comes from.
public enum PlaceOrigin: String, Hashable, Codable, Sendable {
    /// Its file, or the app it was imported from.
    case file
    /// Photos from the same time. The app copied it.
    case nearby
    /// The person.
    case person
    /// The person took the place away, so the app doesn't look for another.
    case removed
}

public enum PictureSize: Int, Hashable, Sendable, CaseIterable {
    case thumb = 400
    case preview = 2048

    /// The longest side in pixels.
    public var longestSide: Int { rawValue }
}

/// Which pictures of a photo are on this device.
public struct PictureSizes: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let thumb = PictureSizes(rawValue: 1)
    public static let preview = PictureSizes(rawValue: 2)
    public static let original = PictureSizes(rawValue: 4)
    public static let all: PictureSizes = [.thumb, .preview, .original]
}
