import Crypto
import Foundation
import GalleryModel
@testable import GalleryLibrary
import Testing

/// The app opens with what the screens showed last, and the library opens
/// behind that.
@Suite struct OpeningTests {
    private let world: World
    init() throws { world = try World() }

    /// A library with a photo and an album, which the person has left.
    private func left() async throws -> (configuration: LibraryConfiguration, state: LibraryState, photo: String) {
        let configuration = world.configuration("Mac"), library = try await SyncedLibraryOpener(configuration).open()
        let photo = try #require(try await library.add(world.file("a.jpg", "photo 1")).added.first)
        try await library.perform(.makeAlbum(id: "album:rome", name: "Rome", kind: .album, parent: nil))
        try await library.perform(.addToAlbum("album:rome", [photo]))
        await library.leave()
        let state = await library.state()
        await library.close()
        return (configuration, state, photo)
    }

    private func first(_ library: some Library, where fits: @escaping (LibraryState) -> Bool = { _ in true }) async -> LibraryState? {
        for await state in library.updates() where fits(state) { return state }
        return nil
    }

    @Test func showsWhatWasLeftBeforeItIsOpen() async throws {
        let (configuration, state, photo) = try await left(), opener = SyncedLibraryOpener(configuration)
        let library = try #require(await opener.openAsLeft())
        // No more than that has been read until someone asks for more.
        let thumb = try await library.picture(of: photo, edit: nil, size: .thumb)
        #expect(String(decoding: thumb, as: UTF8.self) == "thumb of photo 1")
        #expect(await !opener.isOpen)
        #expect(await first(library) == state.atRest)
        #expect(state.photos.count == 1 && state.albums.first?.photos == [photo])
    }

    @Test func aChangeWaitsUntilItIsOpen() async throws {
        let (configuration, _, photo) = try await left(), opener = SyncedLibraryOpener(configuration)
        let library = try #require(await opener.openAsLeft())
        try await library.perform(.setFavorite([photo], true))
        #expect(await opener.isOpen)
        #expect(await first(library)?.photos.first?.isFavorite == true)
        #expect(try await opener.open().state().photos.first?.isFavorite == true)
        // What comes in a stream waits, too.
        var added = 0
        for try await progress in library.importFiles([try world.file("b.jpg", "photo 2")]) { added = progress.added.count }
        #expect(added == 1)
        #expect(await first(library) { $0.photos.count == 2 } != nil)
        await #expect(throws: LibraryError.notFound) { try await library.picture(of: "photo:none", edit: nil, size: .thumb) }
    }

    /// The person may change their mind, or leave the app before it's open.
    @Test func changesKeepTheirOrder() async throws {
        let (configuration, _, photo) = try await left(), opener = SyncedLibraryOpener(configuration)
        let library = try #require(await opener.openAsLeft())
        await opener.finishChanges()
        #expect(await !opener.isOpen)
        let changes = (0..<20).map { number in LibraryChange.setCaption(photo, "\(number)") }
        var tasks: [Task<Void, any Error>] = []
        for change in changes {
            tasks.append(Task { try await library.perform(change) })
            try await Task.sleep(for: .milliseconds(1))
        }
        await opener.finishChanges()
        #expect(try await opener.open().state().photos.first?.caption == "19")
        for task in tasks { try await task.value }
        try await library.perform(.setCaption(photo, "last"))
        #expect(try await opener.open().state().photos.first?.caption == "last")
    }

    /// What another copy of the app or a crash left out comes in as soon as the
    /// library is open.
    @Test func showsWhatIsNewerThanWhatWasLeft() async throws {
        let (configuration, _, photo) = try await left()
        var library = try await SyncedLibraryOpener(configuration).open()
        try await library.perform(.setCaption(photo, "Rome"))
        await library.close()
        let opener = SyncedLibraryOpener(configuration), opening = try #require(await opener.openAsLeft())
        #expect(await first(opening)?.photos.first?.caption == "")
        library = try await opener.open()
        #expect(await first(opening)?.photos.first?.caption == "Rome")
        await library.leave()
        await library.close()
        let last = try #require(await SyncedLibraryOpener(configuration).openAsLeft())
        #expect(await first(last)?.photos.first?.caption == "Rome")
    }

    @Test func opensAllAtOnceWithoutAnything() async throws {
        let new = world.configuration("New"), opener = SyncedLibraryOpener(new)
        #expect(await opener.openAsLeft() == nil)
        let library = try await opener.open()
        await library.leave()
        await library.close()
        // An empty one opens as fast by itself, and may be at its first launch.
        #expect(await SyncedLibraryOpener(new).openAsLeft() == nil)

        let (configuration, state, _) = try await left(), file = KeptState.file(of: configuration.folder), whole = try Data(contentsOf: file)
        #expect(!String(decoding: whole, as: UTF8.self).contains("a.jpg") && whole.range(of: Data("photo".utf8)) == nil)
        var changed = whole
        changed[changed.count - 5] ^= 1
        for content in [nil, Data(), whole.prefix(whole.count / 2), changed, try Data(contentsOf: KeptState.file(of: new.folder))] {
            try? FileManager.default.removeItem(at: file)
            try content?.write(to: file)
            #expect(await SyncedLibraryOpener(configuration).openAsLeft() == nil)
        }
        #expect(try await SyncedLibraryOpener(configuration).open().state().photos == state.photos)
    }

    @Test func bringsBackEverything() async throws {
        let taken = CaptureDate(date: Date(timeIntervalSince1970: 1_700_000_000.125), offset: -12_600), author = Author(device: "Mac", deviceKind: .mac, date: .distantPast)
        let edits = [PhotoEdit(id: "e", steps: EditSteps(crop: .init(x: 0.1, y: 0, width: 0.3, height: 1 / 3)), base: "b", author: author, isLive: true), PhotoEdit(id: "b", steps: nil, author: author)]
        let face = Face(id: "f", area: FaceArea(x: 0.1, y: 1 / 3, width: 0.2, height: 0.3), person: "person:ada", isGuess: true)
        let full = Photo(
            id: "photo:full", name: "ü 🙂.heic", kind: .video, width: 4032, height: 3024, duration: 2.5, camera: "iPhone", originalBytes: 3_000_000_000, added: taken.date, taken: taken,
            place: Place(latitude: -41.9, longitude: 12.5), placeOrigin: .person, caption: "Rome", isFavorite: true, isHidden: true, trashed: taken.date, tags: ["Food/Cake", "Food"], foundTags: ["Food"],
            people: ["person:ada", "person:ben"], faces: [face, Face(id: "g", area: face.area), Face(id: "h", area: face.area, person: "person:ben")], edits: edits, shownEdit: "e",
            burst: "x", isPick: false, isLive: true, hasRaw: true, onDevice: [.thumb, .original])
        // One that's new needs a line in `KeptState`, and one here.
        #expect(Mirror(reflecting: full).children.count == 27)
        let faces = [FaceRef(photo: "photo:full", face: "g"), FaceRef(photo: "photo:3", face: "a"), FaceRef(photo: "photo:gone", face: "b")]
        var state = LibraryState(
            photos: [full] + (0..<(KeptState.partSize + 5)).map { Photo(id: "photo:\($0)", name: "\($0).jpg", width: $0, height: 1, added: taken.date, placeOrigin: [.file, .person, .removed][$0 % 3], tags: ["Food"]) },
            albums: [Album(id: "album:a", name: "A", parent: "album:f", order: "b", cover: "photo:7", photos: ["photo:7", "photo:full"]), Album(id: "album:f", name: "F", kind: .folder)],
            people: [Person(id: "person:ada", name: "Ada", isFeatured: true, cover: "photo:full", contact: ContactLink(id: "1", name: "Ada L"))], hiddenMemories: ["on/12-23"],
            reviews: [
                Review(id: "1", question: .edits(photo: "photo:full", options: ["e", "b"], combined: nil), date: taken.date),
                Review(id: "2", question: .details(photo: "photo:1", DetailOptions(place: [ReviewOption(id: "o", value: Place(latitude: 1, longitude: 2), author: author, isShown: true)])), date: taken.date),
                Review(id: "3", question: .deleted(photo: "photo:1", by: author, change: author, changed: [.caption]), date: taken.date), Review(id: "4", question: .samePerson("a", "b"), date: taken.date),
            ],
            merged: [MergeNote(id: "m", what: .tags(photos: 2), devices: ["Mac"], date: taken.date)], sync: SyncStatus(phase: .failed("No."), lastSync: taken.date, libraryBytes: 5, localBytes: 6),
            tagging: Tagging(isOn: false), faceFinding: FaceFinding(isOn: true, isPossible: true, look: LookState(done: 3, ready: 1, isRunning: true, pause: .hot)),
            faceGroups: [FaceGroup(id: faces[0], faces: faces, likely: "person:ada"), FaceGroup(id: faces[1], faces: [])], similar: [SimilarGroup(photos: ["photo:2", "photo:3"])])
        let file = world.folder.appendingPathComponent("state"), key = SymmetricKey(size: .bits256)
        for _ in 0..<2 {
            try await KeptState.write(state, to: file, key: key)
            let back = await KeptState.read(from: file, key: key)
            #expect(back == state)
            state = LibraryState()
        }
        #expect(await KeptState.read(from: file, key: SymmetricKey(size: .bits256)) == nil)
    }

    @Test func forgetsWhatWasGoingOn() {
        var state = LibraryState(sync: SyncStatus(phase: .syncing, upload: Transfer(done: 1, total: 2)), faceFinding: FaceFinding(look: LookState(done: 1, isRunning: true, pause: .hot)))
        #expect(state.atRest.sync == SyncStatus(phase: .idle) && state.atRest.faceFinding.look == LookState(done: 1))
        state.sync.uploadPause = .lowData
        #expect(state.atRest.sync.uploadPause == nil)
        state.sync.phase = .off
        #expect(state.atRest.sync.phase == .off)
    }
}
