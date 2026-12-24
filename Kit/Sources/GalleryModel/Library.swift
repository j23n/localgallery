import Foundation

/// The library on this device. It works with or without a connection.
public protocol Library: Sendable {
    /// The state now, and again after each change here or on another device.
    /// Every call makes a stream of its own.
    func updates() -> AsyncStream<LibraryState>

    func perform(_ change: LibraryChange) async throws

    /// A picture's data. It's fetched first when it isn't on this device.
    /// - Parameter edit: The version, or nil for the original.
    func picture(of photo: EntityID, edit: EditID?, size: PictureSize) async throws -> Data

    /// A readable copy of the original file, under its own name, or of the
    /// finished picture from another app that is shown. It may have to
    /// be downloaded, so this can take a while. Call `release(_:)` when done
    /// with it.
    func original(of photo: EntityID) async throws -> URL
    func release(_ url: URL) async

    /// Copies files, and what's in folders, into the library. The stream ends when it's done.
    func importFiles(_ urls: [URL]) -> AsyncThrowingStream<ImportProgress, any Error>

    // MARK: Importing from another app

    /// The photos that came from an outside library before, by their IDs there.
    func imported(from contents: OutsideContents) async -> Set<OutsidePhoto.ID>

    /// Copies photos with their albums, or one album, and what changed since
    /// the last time. The stream ends when it's done. It can stop at any
    /// moment, and goes on when it's started again.
    func importPhotos(_ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?) -> AsyncThrowingStream<OutsideProgress, any Error>

    /// Compares the library with what an outside one has, and reads back every
    /// file that came from it and is on this device.
    func check(_ contents: OutsideContents) -> AsyncThrowingStream<OutsideCheck, any Error>

    /// Copies photos out of the library into a folder, as files that any app
    /// opens. It fetches originals that aren't on this device. The stream ends
    /// when it's done; what's there stays when it's stopped before.
    func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<ExportProgress, any Error>

    func sync() async throws
    /// Goes on after a `SyncStatus.Question`: puts the library into the iCloud
    /// account that's signed in now.
    func startAgain() async throws

    // MARK: This device's space

    /// Says whether this device keeps every original (`DeviceStorage`).
    func setKeepsOriginals(_ keeps: Bool) async throws
    /// Deletes the originals on this device that are in iCloud. They come back
    /// when they're opened. Returns how many bytes that freed.
    func freeUpSpace() async throws -> Int64

    // MARK: Devices

    /// A code to type or scan on a new device.
    func pairingCode() async throws -> PairingCode
    /// Waits until a device asks to join with the last code. Cancel the task to stop.
    func joinRequest() async throws -> JoinRequest
    /// Lets the device in, after the person compared the numbers.
    func approve(_ request: JoinRequest) async throws
    func decline(_ request: JoinRequest) async
    func removeDevice(_ id: String) async throws
    /// Lets a device stay that was removed and is back (`SyncNotice.held`).
    func trustDevice(_ id: String) async throws
    /// Ends `SyncNotice.disputed` for the devices in this device's list, after
    /// the person added those again that they still have.
    func keepThisList() async throws
    /// Ends `SyncNotice.disputed` with the recovery code, for the devices in
    /// this device's list. The parameters are those of
    /// `LibraryOpener.recover(code:list:acceptingLosses:)`.
    func settleDevices(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws
    /// Takes away a notice that the person has read.
    func dismiss(_ notice: SyncNotice) async throws

    // MARK: Recovery code

    /// Throws `LibraryError.wrongCode` when it isn't this library's recovery code.
    func checkRecoveryCode(_ code: String) async throws
    /// Puts a code from `LibraryOpener.newRecoveryCode()` in the place of the
    /// current one, once the person has saved it. When it throws, the new code
    /// may count all the same: the person keeps both and tries again with the
    /// same two.
    func changeRecoveryCode(from current: String, to new: String) async throws
}

extension Library {
    public func startAgain() async throws { try await sync() }
    public func trustDevice(_ id: String) async throws { try await sync() }
    public func keepThisList() async throws { try await sync() }
    public func settleDevices(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws {
        try await sync()
    }
    public func dismiss(_ notice: SyncNotice) async throws { try await sync() }
}

/// Opens this device's library, or gets it one.
public protocol LibraryOpener: Sendable {
    /// The library this device already has, or nil on the first launch.
    func open() async throws -> (any Library)?

    /// A new recovery code, for the person to save before `startEmpty(savedCode:)`.
    func newRecoveryCode() async -> String
    func startEmpty(savedCode: String) async throws -> any Library

    /// Asks to join with a code from another device. Returns the number that
    /// both devices show.
    func requestToJoin(code: String) async throws -> String
    /// Joins, once the person said that the numbers match and the other device
    /// approved. It waits for that.
    func confirmJoin() async throws -> any Library

    /// Opens the library with its recovery code.
    /// - Parameters:
    ///   - list: the list of devices to go on with, after
    ///     `LibraryError.chooseDevices`.
    ///   - acceptingLosses: goes on after `LibraryError.incomplete`.
    func recover(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws -> any Library
}

extension LibraryOpener {
    public func recover(code: String) async throws -> any Library {
        try await recover(code: code, list: nil, acceptingLosses: false)
    }
}

/// One of several lists of the library's devices that contradict each other.
public struct DeviceList: Identifiable, Hashable, Sendable {
    public let id: String
    public var changed: Date
    public var devices: [Device]
    /// The devices that stay in the library with this list. The others have to
    /// be added again.
    public var staying: Set<String>

    public init(id: String, changed: Date, devices: [Device], staying: Set<String>) {
        self.id = id
        self.changed = changed
        self.devices = devices
        self.staying = staying
    }
}

public struct PairingCode: Hashable, Sendable {
    public var text: String
    public var expires: Date

    public init(text: String, expires: Date) {
        self.text = text
        self.expires = expires
    }
}

public struct JoinRequest: Identifiable, Hashable, Sendable {
    public let id: String
    public var device: String
    public var deviceKind: Device.Kind
    /// Both devices show it, such as `482 913`.
    public var number: String

    public init(id: String, device: String, deviceKind: Device.Kind, number: String) {
        self.id = id
        self.device = device
        self.deviceKind = deviceKind
        self.number = number
    }
}

public struct ImportProgress: Hashable, Sendable {
    public var done: Int
    public var total: Int
    /// The photos that were new.
    public var added: [EntityID]
    public var failed: [Failure]

    public struct Failure: Hashable, Sendable {
        public var name: String
        public var reason: String
        public init(name: String, reason: String) {
            self.name = name
            self.reason = reason
        }
    }

    public init(done: Int, total: Int, added: [EntityID] = [], failed: [Failure] = []) {
        self.done = done
        self.total = total
        self.added = added
        self.failed = failed
    }
}

/// One change by the person. Each is one step: it happens whole or not at all.
public enum LibraryChange: Hashable, Sendable {
    case setFavorite([EntityID], Bool)
    case setHidden([EntityID], Bool)
    case addTag([EntityID], String)
    case removeTag([EntityID], String)
    /// Has the app find tags itself, or not, on all devices.
    case setFindsTags(Bool)
    case setTaken(EntityID, CaptureDate?)
    case setPlace(EntityID, Place?)
    case setCaption(EntityID, String)

    /// Saves a version and shows it. `base` is the finished picture it starts from, or nil.
    case saveEdit(EntityID, EditSteps, base: EditID?)
    /// Shows a version, or the original for nil.
    case showEdit(EntityID, EditID?)

    /// Moves photos to Recently Deleted.
    case trash([EntityID])
    case restore([EntityID])
    /// Erases photos from all devices, for good.
    case erase([EntityID])

    /// Makes an album or a folder. The person's app picks the ID, such as `album:<UUID>`.
    case makeAlbum(id: EntityID, name: String, kind: Album.Kind, parent: EntityID?)
    case renameAlbum(EntityID, String)
    case moveAlbum(EntityID, parent: EntityID?)
    /// Deletes an album or a folder with what's in it. The photos stay.
    case deleteAlbum(EntityID)
    case addToAlbum(EntityID, [EntityID])
    case removeFromAlbum(EntityID, [EntityID])
    case setAlbumCover(EntityID, EntityID)

    /// Says that a person is on photos, without marking a face.
    case addPerson([EntityID], PersonChoice)
    /// Takes a person off photos. Their faces there lose the name, or get the
    /// one of who it is instead.
    case removePerson([EntityID], EntityID, instead: PersonChoice? = nil)
    /// Marks a face on a photo. The person's app picks its ID with `Face.newID()`.
    case addFace(EntityID, id: String, FaceArea, PersonChoice)
    case nameFace(EntityID, face: String, PersonChoice)
    /// Says that a face isn't the person whose name it has.
    case unnameFace(EntityID, face: String)
    case removeFace(EntityID, face: String)
    /// Gives many faces one name, such as a group's.
    case nameFaces([FaceRef], PersonChoice)
    /// Says that nobody has to know who these are.
    case removeFaces([FaceRef])
    /// Has the app find faces itself, or not, on all devices. Turned off, it
    /// forgets what the faces look like. The names stay.
    case setFindsFaces(Bool)

    case renamePerson(EntityID, String)
    case setPersonHidden(EntityID, Bool)
    case setPersonFeatured(EntityID, Bool)
    /// Shows a person with their face on this photo.
    case setPersonCover(EntityID, EntityID)
    case mergePeople(into: EntityID, from: EntityID)

    /// Hides memories on all devices, or shows them again. The IDs are those of `Memory` in GalleryMemories.
    case setMemoriesHidden([String], Bool)

    case answer(reviewID: String, ReviewAnswer)
}

public enum LibraryError: Error, Hashable, Sendable {
    case notFound
    /// The file isn't on this device, and it can't be fetched now.
    case notReachable
    case wrongCode
    case expired
    /// The other device said no.
    case declined
    /// The recovery code opens several lists of devices, or one that may miss
    /// changes. The person picks the one with the devices they still have.
    case chooseDevices([DeviceList])
    /// Something that the library's devices wrote isn't there, now or for good.
    case incomplete
    /// A sentence to show.
    case failed(String)
}

extension LibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notFound: "It isn’t in the library anymore."
        case .notReachable: "This photo isn’t on this device, and it can’t be downloaded right now."
        case .wrongCode: "That code isn’t right. Check it and try again."
        case .expired: "That code has expired. Get a new one on your other device."
        case .declined: "The other device didn’t let this one in."
        case .chooseDevices: "Your devices don’t agree on which of them are in the library."
        case .incomplete:
            "Not everything that your devices wrote has arrived in iCloud yet. Open LocalGallery on them if you can, and try again later."
        case .failed(let sentence): sentence
        }
    }
}
