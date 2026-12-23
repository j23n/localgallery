import Foundation

/// Everything the screens show, except for the pictures.
public struct LibraryState: Hashable, Sendable {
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
    public var devices: [Device]
    public var sync: SyncStatus
    public var tagging: Tagging
    public var faceFinding: FaceFinding
    /// Largest first.
    public var faceGroups: [FaceGroup]

    public init(
        photos: [Photo] = [], albums: [Album] = [], people: [Person] = [], hiddenMemories: Set<String> = [],
        reviews: [Review] = [], merged: [MergeNote] = [], devices: [Device] = [], sync: SyncStatus = SyncStatus(),
        tagging: Tagging = Tagging(), faceFinding: FaceFinding = FaceFinding(), faceGroups: [FaceGroup] = []
    ) {
        self.photos = photos
        self.albums = albums
        self.people = people
        self.hiddenMemories = hiddenMemories
        self.reviews = reviews
        self.merged = merged
        self.devices = devices
        self.sync = sync
        self.tagging = tagging
        self.faceFinding = faceFinding
        self.faceGroups = faceGroups
    }
}

/// How the app finds tags itself.
public struct Tagging: Hashable, Sendable {
    /// The person's choice, for the whole library. When it's off, the tags the
    /// app found before don't show.
    public var isOn: Bool
    /// The photos it still has to look at.
    public var waiting: Int

    public init(isOn: Bool = true, waiting: Int = 0) {
        self.isOn = isOn
        self.waiting = waiting
    }
}

public struct Album: Identifiable, Hashable, Sendable {
    /// A folder holds albums and folders, an album holds photos.
    public enum Kind: String, Hashable, Sendable { case album, folder }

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

public struct Person: Identifiable, Hashable, Sendable {
    public let id: EntityID
    public var name: String
    public var isHidden: Bool
    public var isFeatured: Bool
    /// A photo that shows them.
    public var cover: EntityID?

    public init(id: EntityID, name: String, isHidden: Bool = false, isFeatured: Bool = false, cover: EntityID? = nil) {
        self.id = id
        self.name = name
        self.isHidden = isHidden
        self.isFeatured = isFeatured
        self.cover = cover
    }

    /// The ID for a new person.
    public static func newID() -> EntityID { "person:\(UUID().uuidString.lowercased())" }
}

public struct Device: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable { case mac, phone, pad }

    public let id: String
    public var name: String
    public var kind: Kind
    public var isThisDevice: Bool
    public var lastSeen: Date?
    /// Away for so long that it holds up erasing deleted photos.
    public var isQuiet: Bool

    public init(
        id: String, name: String, kind: Kind, isThisDevice: Bool = false, lastSeen: Date? = nil, isQuiet: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isThisDevice = isThisDevice
        self.lastSeen = lastSeen
        self.isQuiet = isQuiet
    }
}

public struct SyncStatus: Hashable, Sendable {
    public enum Phase: Hashable, Sendable {
        /// The library is only on this device.
        case off
        case idle
        case syncing
        /// A sentence to show.
        case failed(String)
    }

    /// Sync has stopped until the person says what to do.
    public enum Question: Hashable, Sendable {
        /// The app's data in iCloud was deleted, in iCloud's settings.
        case dataDeleted
        /// Another iCloud account is signed in.
        case otherAccount
    }

    public var phase: Phase
    public var question: Question?
    /// What the person has to know or decide, the most pressing first.
    public var notices: [SyncNotice] = []
    public var lastSync: Date?
    /// Files that still have to go out.
    public var upload: Transfer?
    /// The size of all originals.
    public var libraryBytes: Int64
    /// What the library takes on this device.
    public var localBytes: Int64
    public var storage = DeviceStorage()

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

extension SyncStatus {
    /// Whether this device sends nothing until the person did something.
    public var isPaused: Bool { question != nil || notices.contains(where: \.stopsSync) }
    public var needsPerson: Bool { question != nil || !notices.isEmpty }
}

/// Something about sync that only the person can settle, or has to know.
public enum SyncNotice: Hashable, Sendable {
    /// This device was removed on another one.
    case removed
    /// The library's list of devices doesn't have this one, although nobody
    /// removed it.
    case leftOut
    /// A device that was removed is in the list again: `Library.removeDevice(_:)`
    /// or `Library.trustDevice(_:)`.
    case held(id: String, name: String)
    /// Devices don't agree on who is in the library:
    /// `Library.settleDevices(code:list:acceptingLosses:)` or
    /// `Library.keepThisList()`.
    case disputed
    /// For more than a day, this device has waited for something that this one
    /// wrote. Removing it ends the wait.
    case waiting(id: String, name: String)
    /// Another device wrote something that only a newer version can read.
    case needsNewerApp
    /// Another library was started in the same place.
    /// - Parameter joinsIt: whether this device should join that one, or the
    ///   other way around.
    case otherLibrary(joinsIt: Bool)
    case recoveryCodeChanged
    /// Albums, people and photos, by name, that hold more than can be synced.
    case tooLarge([String])
    /// For more than a day, there has been something that can't be read.
    case unreadable
    /// For days, not everything that these devices wrote has arrived.
    case behind([String])

    public var stopsSync: Bool {
        switch self {
        case .removed, .leftOut, .held, .waiting: true
        case .disputed, .needsNewerApp, .otherLibrary, .recoveryCodeChanged, .tooLarge, .unreadable, .behind: false
        }
    }
}

/// Which originals are on this device. Thumbnails always are.
public struct DeviceStorage: Hashable, Sendable {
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

public struct Transfer: Hashable, Sendable {
    public var done: Int64
    public var total: Int64

    public init(done: Int64, total: Int64) {
        self.done = done
        self.total = total
    }

    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
}

/// Changes from several devices that went together without a question.
public struct MergeNote: Identifiable, Hashable, Sendable {
    public enum What: Hashable, Sendable {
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
