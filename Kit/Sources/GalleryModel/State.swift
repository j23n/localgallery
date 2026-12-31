import Foundation

/// Everything the screens show, except for the pictures.
public struct LibraryState: Hashable, Codable, Sendable {
    /// Newest first, with hidden and trashed ones.
    public var photos: [Photo]
    /// In no particular order; `Album.parent` and `Album.order` arrange them.
    public var albums: [Album]
    public var people: [Person]
    /// The IDs of memories that the person doesn't want to see.
    public var hiddenMemories: Set<String>
    public var reviews: [Review]
    /// What was merged without asking in the last days, newest first.
    public var merged: [MergeNote]
    public var sync: SyncStatus
    public var tagging: Tagging
    public var faceFinding: FaceFinding
    /// Largest first.
    public var faceGroups: [FaceGroup]
    /// Newest first.
    public var similar: [SimilarGroup]

    public init(
        photos: [Photo] = [], albums: [Album] = [], people: [Person] = [], hiddenMemories: Set<String> = [],
        reviews: [Review] = [], merged: [MergeNote] = [], sync: SyncStatus = SyncStatus(),
        tagging: Tagging = Tagging(), faceFinding: FaceFinding = FaceFinding(), faceGroups: [FaceGroup] = [],
        similar: [SimilarGroup] = []
    ) {
        self.photos = photos
        self.albums = albums
        self.people = people
        self.hiddenMemories = hiddenMemories
        self.reviews = reviews
        self.merged = merged
        self.sync = sync
        self.tagging = tagging
        self.faceFinding = faceFinding
        self.faceGroups = faceGroups
        self.similar = similar
    }
}

/// How the app finds tags itself.
public struct Tagging: Hashable, Codable, Sendable {
    /// The person's choice, for the whole library. When it's off, the tags the
    /// app found before don't show.
    public var isOn: Bool
    public var look: LookState

    public init(isOn: Bool = true, look: LookState = LookState()) {
        self.isOn = isOn
        self.look = look
    }
}

/// How far the app is with looking at all photos, for tags or for faces.
public struct LookState: Hashable, Codable, Sendable {
    /// The photos it has looked at.
    public var done: Int
    /// Those that it can look at now.
    public var ready: Int
    /// Those whose pictures aren't on this device yet.
    public var away: Int
    /// Those that a look failed on.
    public var failed: Int
    /// Whether it looks at photos. While an import runs, also when it has
    /// caught up with that.
    public var isRunning: Bool
    /// Why it doesn't go on with those that are ready. Nil also when it's about
    /// to begin.
    public var pause: LookPause?

    public init(done: Int = 0, ready: Int = 0, away: Int = 0, failed: Int = 0, isRunning: Bool = false, pause: LookPause? = nil) {
        self.done = done
        self.ready = ready
        self.away = away
        self.failed = failed
        self.isRunning = isRunning
        self.pause = pause
    }

    /// The photos it still has to look at.
    public var waiting: Int { ready + away }
    /// How far it is, while it looks at photos.
    public var progress: LookProgress? { isRunning ? LookProgress(done: done, total: done + ready) : nil }
}

/// Why the app doesn't look at photos for now. It goes on by itself once that's
/// over.
public enum LookPause: Hashable, Codable, Sendable {
    case lowPower
    case hot
    /// Nobody can have it go on now.
    case tooHot
}

/// How far the app is with looking at photos, for tags or for faces.
public struct LookProgress: Hashable, Sendable {
    public var done: Int
    /// Those, and the ones that it can look at now. Photos whose pictures
    /// aren't on this device don't count.
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

public struct Album: Identifiable, Hashable, Codable, Sendable {
    /// A folder holds albums and folders, an album holds photos.
    public enum Kind: String, Hashable, Codable, Sendable { case album, folder }

    public let id: EntityID
    public var name: String
    public var kind: Kind
    /// The folder it's in; nil at the top.
    public var parent: EntityID?
    /// Sorts it among its siblings, compared as text.
    public var order: String
    public var cover: EntityID?
    /// In the album's order.
    public var photos: [EntityID]

    public init(
        id: EntityID, name: String, kind: Kind = .album, parent: EntityID? = nil, order: String = "",
        cover: EntityID? = nil, photos: [EntityID] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parent = parent
        self.order = order
        self.cover = cover
        self.photos = photos
    }

    /// The ID for a new album or folder. SyncKit takes only lowercase letters in it.
    public static func newID() -> EntityID { "album:\(UUID().uuidString.lowercased())" }
}

public struct Person: Identifiable, Hashable, Codable, Sendable {
    public let id: EntityID
    public var name: String
    public var isHidden: Bool
    public var isFeatured: Bool
    /// A photo that shows them.
    public var cover: EntityID?
    /// Who they are in the address book.
    public var contact: ContactLink?
    /// Who they are in the People app: an ID there, the same on all devices.
    /// It stays when People joins that person with another one (`PeopleBook`).
    public var peopleID: String?

    public init(
        id: EntityID, name: String, isHidden: Bool = false, isFeatured: Bool = false, cover: EntityID? = nil,
        contact: ContactLink? = nil, peopleID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.isHidden = isHidden
        self.isFeatured = isFeatured
        self.cover = cover
        self.contact = contact
        self.peopleID = peopleID
    }

    /// The ID for a new person.
    public static func newID() -> EntityID { "person:\(UUID().uuidString.lowercased())" }
}

/// What the library knows of the devices that have it. SyncKit has the rest.
public enum Device {
    public enum Kind: String, Hashable, Codable, Sendable { case mac, phone, pad }
}

public struct SyncStatus: Hashable, Codable, Sendable {
    public enum Phase: Hashable, Codable, Sendable {
        /// The library is only on this device.
        case off
        case idle
        case syncing
        /// A sentence to show.
        case failed(String)
    }

    public var phase: Phase
    public var lastSync: Date?
    /// Files that still have to go out.
    public var upload: Transfer?
    /// The size of all originals.
    public var libraryBytes: Int64
    /// What the library takes on this device.
    public var localBytes: Int64
    public var storage = DeviceStorage()
    /// Whether this device sends files on cellular data too.
    public var uploadsOnCellular = true
    /// Why files wait although sync works. Nil when they may go up.
    public var uploadPause: UploadPause?

    public init(
        phase: Phase = .off, lastSync: Date? = nil, upload: Transfer? = nil, libraryBytes: Int64 = 0,
        localBytes: Int64 = 0
    ) {
        self.phase = phase
        self.lastSync = lastSync
        self.upload = upload
        self.libraryBytes = libraryBytes
        self.localBytes = localBytes
    }
}

/// Why files don't go up for now. They go on by themselves on another
/// connection.
public enum UploadPause: Hashable, Codable, Sendable {
    /// The device is on cellular data or a personal hotspot, and the person
    /// doesn't want uploads there.
    case cellular
    /// Low Data Mode is on for the network.
    case lowData
}

/// Which originals are on this device. Thumbnails always are.
public struct DeviceStorage: Hashable, Codable, Sendable {
    /// Whether it keeps every original. Otherwise it fetches one when it's
    /// opened, and deletes some when the device gets full.
    public var keepsOriginals: Bool
    /// The size of the originals here that could be deleted, because they have
    /// gone up.
    public var freeable: Int64
    /// The size of the originals that should be here but don't fit.
    public var missing: Int64

    public init(keepsOriginals: Bool = true, freeable: Int64 = 0, missing: Int64 = 0) {
        self.keepsOriginals = keepsOriginals
        self.freeable = freeable
        self.missing = missing
    }
}

public struct Transfer: Hashable, Codable, Sendable {
    public var done: Int64
    public var total: Int64

    public init(done: Int64, total: Int64) {
        self.done = done
        self.total = total
    }

    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
}

/// Changes from several devices that went together without a question.
public struct MergeNote: Identifiable, Hashable, Codable, Sendable {
    public enum What: Hashable, Codable, Sendable {
        case addedToAlbum(name: String, photos: Int)
        case tags(photos: Int)
        case favorites(photos: Int)
    }

    public let id: String
    public var what: What
    public var devices: [String]
    public var date: Date

    public init(id: String, what: What, devices: [String], date: Date) {
        self.id = id
        self.what = what
        self.devices = devices
        self.date = date
    }
}
