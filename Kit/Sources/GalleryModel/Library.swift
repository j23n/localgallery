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

    /// Where this device keeps small pictures that it made from these. Nil when
    /// it can't keep any.
    var shelf: (any PictureShelf)? { get }

    /// A readable copy of the original file, under its own name, or of the
    /// finished picture from another app that is shown. It may have to
    /// be downloaded, so this can take a while. Call `release(_:)` when done
    /// with it.
    func original(of photo: EntityID) async throws -> URL
    /// A readable copy of a Live Photo's video, the one that goes with the
    /// version that is shown (`Photo.playsLive`). Like the original, it may have
    /// to be downloaded, and goes back with `release(_:)`.
    func liveVideo(of photo: EntityID) async throws -> URL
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

    /// The photos that the outside library no longer has to keep: what it has for
    /// them is here, and every file has gone up with sync too. None while the
    /// library syncs through a folder, which may be on this device only.
    /// - Parameter comparing: also reads the files here back, and compares the
    ///   originals with those in the outside library.
    func backedUp(from contents: OutsideContents, comparing outside: (any OutsideLibrary)?) async throws -> Set<OutsidePhoto.ID>

    /// Copies photos out of the library into a folder, as files that any app
    /// opens. It fetches originals that aren't on this device. The stream ends
    /// when it's done; what's there stays when it's stopped before.
    func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<ExportProgress, any Error>

    /// Sends the files that other devices don't have yet, and fetches those that
    /// belong on this one. Returns when it's done, which can take hours.
    func transfer() async throws

    /// Says whether this device sends files on cellular data too
    /// (`SyncStatus.uploadsOnCellular`). Changes to the library always go out.
    func setUploadsOnCellular(_ uploads: Bool) async throws

    // MARK: This device's space

    /// Says whether this device keeps every original (`DeviceStorage`).
    func setKeepsOriginals(_ keeps: Bool) async throws
    /// Deletes the originals on this device that sync has elsewhere too. They come back
    /// when they're opened. Returns how many bytes that freed.
    func freeUpSpace() async throws -> Int64

    /// Goes on looking for faces and tags, also while the device saves power or
    /// is warm, and tries again where a look failed.
    func resumeLooking() async
}

extension Library {
    public var shelf: (any PictureShelf)? { nil }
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

/// One change, by the person if it doesn't say otherwise. Each is one step: it
/// happens whole or not at all.
public enum LibraryChange: Hashable, Sendable {
    case setFavorite([EntityID], Bool)
    case setHidden([EntityID], Bool)
    case addTag([EntityID], String)
    case removeTag([EntityID], String)
    /// Has the app find tags itself, or not, on all devices.
    case setFindsTags(Bool)
    /// Forgets tags on all devices, and looks at every photo again while the app
    /// finds tags.
    case resetTags(LookReset)
    case setTaken(EntityID, CaptureDate?)
    /// The same for many photos, such as those of a camera whose clock was off.
    case setTimes([EntityID: CaptureDate])
    /// Says where photos were taken. Nil takes their places away, and the app
    /// suggests none for them again.
    case setPlace([EntityID], Place?)
    /// Gives each photo a place of its own, such as those that the app suggested
    /// (`MissingPlaces` in GalleryPlaces).
    case setPlaces([EntityID: Place])
    /// Undoes that for photos that had no place. The app can suggest one again.
    case forgetPlaces([EntityID])
    case setCaption(EntityID, String)

    /// Saves a version and shows it. `base` is the finished picture it starts from, or nil.
    case saveEdit(EntityID, EditSteps, base: EditID?)
    /// Shows a version, or the original for nil.
    case showEdit(EntityID, EditID?)

    /// Moves photos to Recently Deleted.
    case trash([EntityID])
    case restore([EntityID])
    /// Settles a group of similar photos: moves some to Recently Deleted, and
    /// remembers that the person chose to keep the others.
    case chooseSimilar(keep: [EntityID], trash: [EntityID])
    /// Erases photos from all devices, for good.
    case erase([EntityID])

    /// Makes an album or a folder. The person's app picks the ID, such as `album:<UUID>`.
    case makeAlbum(id: EntityID, name: String, kind: Album.Kind, parent: EntityID?)
    case renameAlbum(EntityID, String)
    /// Moves an album or a folder, also among its neighbors.
    case moveAlbum(EntityID, to: AlbumSpot)
    /// Deletes a folder. What's in it takes its place.
    case removeFolder(EntityID)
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
    /// Says which of some faces are a person and which aren't.
    case checkFaces(EntityID, are: [FaceRef], areNot: [FaceRef])
    /// Says that nobody has to know who these are.
    case removeFaces([FaceRef])
    /// Has the app find faces itself, or not, on all devices. Turned off, it
    /// forgets what the faces look like. The names stay.
    case setFindsFaces(Bool)
    /// Forgets faces on all devices, and looks at every photo again while the
    /// app finds faces.
    case resetFaces(LookReset)

    case renamePerson(EntityID, String)
    case setPersonHidden(EntityID, Bool)
    case setPersonFeatured(EntityID, Bool)
    /// Shows a person with their face on this photo.
    case setPersonCover(EntityID, EntityID)
    /// Links a person to someone in the address book, or takes the link away for nil.
    case setPersonContact(EntityID, ContactLink?)
    /// Says who they are in the People app.
    case setPersonPeopleID(EntityID, String?)
    case mergePeople(into: EntityID, from: EntityID)

    /// Hides memories on all devices, or shows them again. The IDs are those of `Memory` in GalleryMemories.
    case setMemoriesHidden([String], Bool)

    case answer(reviewID: String, ReviewAnswer)
}

/// What a reset of faces or tags forgets.
public enum LookReset: String, Hashable, Sendable {
    /// What the app found itself.
    case found
    /// Also what the person did: their people, or the tags they added.
    case everything
}

public enum LibraryError: Error, Hashable, Sendable {
    case notFound
    /// The file isn't on this device, and it can't be fetched now.
    case notReachable
    /// A sentence to show.
    case failed(String)
}

extension LibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notFound: "It isn’t in the library anymore."
        case .notReachable: "This photo isn’t on this device, and it can’t be downloaded right now."
        case .failed(let sentence): sentence
        }
    }
}
