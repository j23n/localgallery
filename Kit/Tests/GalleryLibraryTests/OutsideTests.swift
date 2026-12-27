import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Another app's library, made up. It can fail, and change between two runs.
final class MadeUpLibrary: OutsideLibrary, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: String] = [:]
    private var copied: [String] = []
    private var written: [URL] = []
    var photos: [OutsidePhoto] = []
    var albums: [OutsideAlbum] = []
    /// What goes wrong with a file, by the photo's ID and the file's part.
    var failures: [String: any Error] = [:]
    /// Called before each copy.
    var onCopy: @Sendable (String) -> Void = { _ in }

    /// Adds a photo, or puts another in its place.
    /// - Parameter parts: what's in its files.
    func put(_ id: String, _ parts: [OutsideFile.Part: String], _ change: (inout OutsidePhoto) -> Void = { _ in }) {
        let names: [OutsideFile.Part: String] = [.original: "IMG_\(id).HEIC", .raw: "IMG_\(id).DNG", .live: "IMG_\(id).MOV", .edited: "FullSizeRender.jpg",
                                                 .editedLive: "FullSizeRender.mov", .recipe: "Adjustments.plist"]
        var photo = OutsidePhoto(id: id + "/L0/001", name: "IMG_\(id).HEIC", taken: Date(timeIntervalSince1970: 1_790_000_000), added: Date(timeIntervalSince1970: 1_790_000_100),
                                 files: parts.keys.sorted { $0.rawValue < $1.rawValue }.map { OutsideFile($0, name: names[$0]!, bytes: Int64(parts[$0]!.utf8.count)) })
        change(&photo)
        for (part, text) in parts { lock.withLock { files[photo.id + part.rawValue] = text } }
        if let index = photos.firstIndex(where: { $0.id == photo.id }) { photos[index] = photo } else { photos.append(photo) }
    }

    func change(_ id: String, _ change: (inout OutsidePhoto) -> Void) { change(&photos[photos.firstIndex { $0.id == id + "/L0/001" }!]) }

    var contents: OutsideContents { OutsideContents(photos: photos, albums: albums) }
    func contents(report: @escaping @Sendable (Int, Int) -> Void) async throws -> OutsideContents { contents }

    func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {
        onCopy(photo.id)
        try Task.checkCancellation()
        let key = photo.id + file.part.rawValue
        if let failure = lock.withLock({ failures[key] }) { throw failure }
        lock.withLock { copied.append(key); written.append(url) }
        try Data(#require(lock.withLock { files[key] }).utf8).write(to: url, options: .withoutOverwriting)
    }

    /// The files that were read since the last time.
    func takeCopied() -> [String] { lock.withLock { defer { copied = [] }; return copied.sorted() } }

    /// Where the import had the files put.
    var places: [URL] { lock.withLock { written } }
}

extension SyncedLibrary {
    @discardableResult
    func bring(_ outside: MadeUpLibrary, album: String? = nil) async throws -> OutsideProgress {
        var last = OutsideProgress()
        for try await progress in importPhotos(outside.contents, from: outside, album: album) { last = progress }
        return last
    }

    func compare(_ outside: MadeUpLibrary) async throws -> OutsideCheck {
        var last = OutsideCheck()
        for try await check in check(outside.contents) { last = check }
        return last
    }

    func photo(_ name: String) async throws -> Photo { try #require(await state().photos.first { $0.name == name }) }
}

@Suite struct OutsideTests {
    let world: World, mac: SyncedLibrary, outside = MadeUpLibrary()

    init() async throws {
        world = try World()
        mac = try await world.first()
    }

    @Test func bringsEverythingOfAPhoto() async throws {
        outside.put("1", [.original: "photo one", .raw: "raw one", .live: "live one", .edited: "photo one, warm", .editedLive: "live one, warm", .recipe: "warm"]) {
            $0.place = Place(latitude: 54.91, longitude: 8.31)
            $0.offset = -25_200
            $0.caption = "At the beach"
            $0.tags = ["Beach", "Rating/4"]
            $0.isFavorite = true
            $0.burst = "burst"
            $0.edited = Date(timeIntervalSince1970: 1_790_500_000)
        }
        let progress = try await mac.bring(outside)
        #expect(progress.done == 1 && progress.added == 1 && progress.failed.isEmpty && progress.doneBytes == progress.totalBytes)
        let photo = try await mac.photo("IMG_1.HEIC"), edit = try #require(photo.shown)
        #expect(photo.taken == CaptureDate(date: Date(timeIntervalSince1970: 1_790_000_000), offset: -25_200))
        #expect(photo.place == Place(latitude: 54.91, longitude: 8.31) && photo.caption == "At the beach" && photo.tags == ["Beach", "Rating/4"])
        #expect(photo.isFavorite && !photo.isHidden && photo.isLive && photo.hasRaw && photo.burst == "burst" && photo.isPick)
        #expect(photo.added == Date(timeIntervalSince1970: 1_790_000_100))
        #expect(edit.fileExtension == "jpg")
        #expect(edit.steps == nil && edit.base == nil && edit.author.date == Date(timeIntervalSince1970: 1_790_500_000) && edit.author.device == "Mac")
        #expect(try await mac.text(photo.id, edit.id) == "thumb of photo one, warm")
        #expect(try await mac.text(photo.id) == "thumb of photo one")
        let url = try await mac.original(of: photo.id)
        #expect(url.lastPathComponent == "IMG_1.jpg")
        #expect(try Data(contentsOf: url) == Data("photo one, warm".utf8))

        // Each version has its own video, but one with the app's own steps has none.
        #expect(edit.isLive && photo.playsLive)
        #expect(try await mac.liveText(photo.id) == "live one, warm")
        try await mac.perform(.showEdit(photo.id, nil))
        #expect(try await mac.liveText(photo.id) == "live one")
        try await mac.perform(.saveEdit(photo.id, EditSteps(mono: .init()), base: nil))
        #expect(try await !mac.photo("IMG_1.HEIC").playsLive)
        await #expect(throws: LibraryError.notFound) { try await mac.liveVideo(of: photo.id) }
        try await mac.perform(.showEdit(photo.id, edit.id))

        let folder = world.folder.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for try await _ in mac.exportFiles(.photos([photo.id]), to: folder) {}
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasSuffix(".xmp") }.sorted()
        #expect(files == ["IMG_1 edited.jpg", "IMG_1 edited.mov", "IMG_1.DNG", "IMG_1.HEIC", "IMG_1.mov"])

        let check = try await mac.compare(outside)
        #expect(check.isComplete && check.good == 1)
        // Its device can say who made it, and another device gets all of it.
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        #expect(try await phone.photo("IMG_1.HEIC").shownEdit == edit.id)
        #expect(try await phone.text(photo.id, edit.id) == "thumb of photo one, warm")
    }

    @Test func takesTheOffsetFromTheFile() async throws {
        outside.put("1", [.original: "photo one"])
        try await mac.bring(outside)
        // The made-up reader finds two hours in every file.
        #expect(try await mac.photo("IMG_1.HEIC").taken == CaptureDate(date: Date(timeIntervalSince1970: 1_790_000_000), offset: 7200))
    }

    @Test func aSecondRunReadsNoFiles() async throws {
        outside.put("1", [.original: "photo one", .edited: "photo one, warm", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        outside.put("2", [.original: "photo two"])
        outside.albums = [OutsideAlbum(id: "a", name: "Sylt", photos: ["2/L0/001", "1/L0/001"])]
        try await mac.bring(outside)
        #expect(await mac.imported(from: outside.contents).count == 2)
        _ = outside.takeCopied()
        try await mac.syncDocuments()
        #expect(try await !mac.engine.hasUnsentEdits())
        let progress = try await mac.bring(outside)
        #expect(progress.done == 2 && progress.added == 0 && progress.updated == 0 && progress.kept.isEmpty)
        #expect(outside.takeCopied().isEmpty)
        #expect(try await !mac.engine.hasUnsentEdits())
    }

    @Test func goesOnAfterAStop() async throws {
        for number in 10..<40 { outside.put("\(number)", [.original: "photo \(number)"]) }
        outside.albums = [OutsideAlbum(id: "a", name: "All", photos: outside.photos.map(\.id).reversed())]
        let mac = mac, contents = outside.contents, outside = outside
        for try await progress in mac.importPhotos(contents, from: outside, album: nil) where progress.done >= 7 { break }
        // The run ends a little later.
        await mac.lastImport?.value
        let known = await mac.imported(from: contents).count
        #expect(known >= 7 && known < 30)
        _ = outside.takeCopied()
        let progress = try await mac.bring(outside)
        #expect(progress.done == 30 && progress.failed.isEmpty)
        #expect(outside.takeCopied().count == 30 - known)
        let state = await mac.state(), names = Dictionary(uniqueKeysWithValues: state.photos.map { ($0.id, $0.name) })
        #expect(state.albums.first?.photos.compactMap { names[$0] } == (10..<40).reversed().map { "IMG_\($0).HEIC" })
        #expect(try await mac.compare(outside).isComplete)
    }

    @Test func aRunWaitsForTheOneThatWasStopped() async throws {
        for number in 10..<30 { outside.put("\(number)", [.original: "photo \(number)"]) }
        let mac = mac, contents = outside.contents, outside = outside
        for try await progress in mac.importPhotos(contents, from: outside, album: nil) where progress.done >= 3 { break }
        let progress = try await mac.bring(outside)
        #expect(progress.done == 20 && progress.failed.isEmpty && progress.added < 18)
        #expect(await mac.state().photos.count == 20)
    }

    @Test func albumsAndFolders() async throws {
        for number in 1...4 { outside.put("\(number)", [.original: "photo \(number)"]) }
        func id(_ number: Int) -> String { "\(number)/L0/001" }
        outside.albums = [OutsideAlbum(id: "f", name: "Trips", kind: .folder), OutsideAlbum(id: "a", name: "Sylt", parent: "f", cover: id(1), photos: [id(3), id(1), id(2)]),
                          OutsideAlbum(id: "b", name: "Empty")]
        try await mac.bring(outside)
        var state = await mac.state()
        #expect(state.albums.map(\.name) == ["Trips", "Sylt", "Empty"])
        let folder = state.albums[0], names = Dictionary(uniqueKeysWithValues: state.photos.map { ($0.id, $0.name) })
        let photos = Dictionary(uniqueKeysWithValues: state.photos.map { ($0.name, $0.id) })
        func here(_ number: Int) -> String { photos["IMG_\(number).HEIC"]! }
        #expect(folder.kind == .folder && state.albums[1].parent == folder.id && state.albums[1].cover == here(1))
        #expect(state.albums[1].photos.map { names[$0] } == ["IMG_3.HEIC", "IMG_1.HEIC", "IMG_2.HEIC"])

        // The person takes one out and adds one. The other app renames the
        // album, takes another out and sorts.
        try await mac.perform(.removeFromAlbum(state.albums[1].id, [here(3)]))
        let own = try #require(try await mac.add(world.file("own.jpg", "photo of mine")).added.first)
        try await mac.perform(.addToAlbum(state.albums[1].id, [own]))
        outside.albums[1].name = "Sylt in fall"
        outside.albums[1].photos = [id(4), id(3), id(2)]
        try await mac.bring(outside)
        state = await mac.state()
        #expect(state.albums[1].name == "Sylt in fall")
        #expect(state.albums[1].photos == [here(4), here(2), own])
        #expect(try await mac.compare(outside).isComplete)

        // One that's deleted here stays away, and a name from here stays.
        try await mac.perform(.renameAlbum(state.albums[1].id, "Mine"))
        try await mac.perform(.deleteAlbum(state.albums[2].id))
        outside.albums[1].name = "Sylt again"
        try await mac.bring(outside)
        #expect(await mac.state().albums.map(\.name) == ["Trips", "Mine"])
    }

    @Test func anotherImportKeepsTheTreeThatThePersonMade() async throws {
        outside.put("1", [.original: "photo 1"])
        outside.albums = [OutsideAlbum(id: "f", name: "Folder", kind: .folder), OutsideAlbum(id: "g", name: "Trips", kind: .folder, parent: "f"),
                          OutsideAlbum(id: "a", name: "Sylt", parent: "g"), OutsideAlbum(id: "b", name: "Rome", parent: "g"), OutsideAlbum(id: "c", name: "Cats")]
        try await mac.bring(outside)
        func id(_ name: String) async throws -> String { try #require(await mac.state().albums.first { $0.name == name }?.id) }
        func tree() async -> [[String]] { await mac.state().albumTree().map { [$0.album.name] + $0.children.map(\.album.name) } }
        try await mac.perform(.removeFolder(id("Folder")))
        try await mac.perform(.moveAlbum(id("Rome"), to: AlbumSpot(parent: id("Trips"), before: id("Sylt"))))
        try await mac.perform(.moveAlbum(id("Cats"), to: AlbumSpot(before: id("Trips"))))
        #expect(await tree() == [["Cats"], ["Trips", "Rome", "Sylt"]])
        outside.albums.insert(OutsideAlbum(id: "d", name: "Oslo", parent: "g"), at: 4)
        try await mac.bring(outside)
        #expect(await tree() == [["Cats"], ["Trips", "Rome", "Sylt", "Oslo"]])
    }

    @Test func oneAlbumFirst() async throws {
        for number in 1...3 { outside.put("\(number)", [.original: "photo \(number)"]) }
        outside.albums = [OutsideAlbum(id: "f", name: "Trips", kind: .folder), OutsideAlbum(id: "a", name: "Sylt", parent: "f", photos: ["2/L0/001"]),
                          OutsideAlbum(id: "b", name: "Best", photos: ["1/L0/001", "2/L0/001"])]
        #expect(try await mac.bring(outside, album: "a").total == 1)
        #expect(await mac.state().albums.map(\.name) == ["Trips", "Sylt"])
        try await mac.bring(outside)
        let state = await mac.state()
        #expect(state.albums.map(\.name) == ["Trips", "Sylt", "Best"] && state.albums[2].photos.count == 2 && state.photos.count == 3)
    }

    @Test func bringsWhatChangedAndKeepsWhatThePersonDid() async throws {
        outside.put("1", [.original: "photo one"]) {
            $0.caption = "One"
            $0.tags = ["Old", "Both"]
        }
        outside.put("2", [.original: "photo two"]) { $0.caption = "Two" }
        try await mac.bring(outside)
        let two = try await mac.photo("IMG_2.HEIC").id
        try await mac.perform(.setCaption(two, "My own words"))
        try await mac.perform(.addTag([try await mac.photo("IMG_1.HEIC").id], "Mine"))
        let later = Date(timeIntervalSince1970: 1_700_000_000)
        outside.change("1") {
            $0.caption = nil
            $0.tags = ["Both", "New"]
            $0.taken = later
            $0.isFavorite = true
            $0.place = Place(latitude: 1, longitude: 2)
        }
        outside.change("2") {
            $0.caption = "Two, again"
            $0.isHidden = true
        }
        let progress = try await mac.bring(outside)
        #expect(progress.updated == 2 && progress.matched == 0 && progress.kept == ["IMG_2.HEIC"])
        let first = try await mac.photo("IMG_1.HEIC"), second = try await mac.photo("IMG_2.HEIC")
        #expect(first.caption == "" && first.tags == ["Both", "Mine", "New"] && first.isFavorite && first.place?.longitude == 2)
        #expect(first.taken == CaptureDate(date: later, offset: 7200))
        #expect(second.caption == "My own words" && second.isHidden)
        // It isn't said again.
        #expect(try await mac.bring(outside).kept.isEmpty)
    }

    /// The app's own tags are no change by the person, and one that they took
    /// off stays off.
    @Test func findsTagsOfItsOwnToo() async throws {
        let world = try World()
        var configuration = world.configuration("Mac")
        configuration.tagger = TextTagger()
        let library = try await world.start(configuration)
        outside.put("1", [.original: "photo dog beach"]) { $0.tags = ["Animals/Dog"] }
        try await library.bring(outside)
        await library.looking.finish()
        let photo = try await library.photo("IMG_1.HEIC")
        #expect(photo.tags == ["Animals/Dog", "Nature/Beach"] && photo.foundTags == ["Nature/Beach"])
        #expect(await library.looks().tags.waiting == 0)

        try await library.perform(.removeTag([photo.id], "Nature/Beach"))
        outside.change("1") { $0.tags = ["Animals/Dog", "Nature/Beach", "Summer"] }
        #expect(try await library.bring(outside).kept == ["IMG_1.HEIC"])
        #expect(try await library.photo("IMG_1.HEIC").tags == ["Animals/Dog", "Summer"])
    }

    @Test func findsFacesOnWhatItBrings() async throws {
        let world = try World(), finder = TextFinder()
        var configuration = world.configuration("Mac")
        configuration.faceFinder = finder
        let library = try await world.start(configuration)
        try await library.perform(.setFindsFaces(true))
        outside.put("1", [.original: "photo ada:1 tom:1"])
        try await library.bring(outside)
        await library.looking.finish()
        #expect(try await library.photo("IMG_1.HEIC").faces.count == 2)
        #expect(await library.look { catalog in catalog.index.allPrints().compactMap { catalog.index.prints($0.id)?.prints.count } } == [2])
        // The next run doesn't look again.
        try await library.bring(outside)
        await library.looking.finish()
        #expect(finder.count == 1)
        #expect(await library.looks().faces.waiting == 0)
    }

    /// Every photo is in before the first look is done.
    @Test func bringsPhotosWithoutWaitingForALook() async throws {
        let world = try World(), finder = HeldFinder()
        var configuration = world.configuration("Mac")
        configuration.faceFinder = finder
        let library = try await world.start(configuration)
        try await library.perform(.setFindsFaces(true))
        for name in 1...30 { outside.put("\(name)", [.original: "photo \(name)"]) }
        #expect(try await library.bring(outside).added == 30)
        #expect(await library.state().photos.count == 30)
        #expect(await library.looks().faces.waiting == 30)
        finder.release()
        await library.looking.finish()
        #expect(await library.state().faceFinding.look == LookState(done: 30))
    }

    /// The faces of the first photos are there while the last is on its way.
    @Test func looksAtPhotosDuringTheImport() async throws {
        let world = try World(), last = DispatchSemaphore(value: 0), outside = outside
        var configuration = world.configuration("Mac")
        configuration.faceFinder = TextFinder()
        configuration.tagger = TextTagger()
        let library = try await world.start(configuration)
        try await library.perform(.setFindsFaces(true))
        for name in 1...3 { outside.put("\(name)", [.original: "photo dog ada:\(name)"]) }
        outside.onCopy = { if $0.hasPrefix("3/") { last.wait() } }
        let run = Task { try await library.bring(outside) }
        defer { last.signal() }
        for _ in 0..<200 where await library.looks().faces.done < 2 {
            try await Task.sleep(for: .milliseconds(50))
            // As the next photo of a longer import does.
            await library.startLooking()
        }
        // It has caught up, and says that it goes on.
        #expect(await library.looks().faces.progress == LookProgress(done: 2, total: 2))
        #expect(await library.looks().tags.progress == LookProgress(done: 2, total: 2))
        last.signal()
        #expect(try await run.value.added == 3)
        await library.looking.finish()
        #expect(await library.state().faceFinding.look == LookState(done: 3))
        #expect(await library.state().tagging.look == LookState(done: 3))
    }

    /// What an import brought before it stopped or failed is looked at too.
    @Test(arguments: [true, false]) func looksAtWhatAnImportLeft(isStopped: Bool) async throws {
        let world = try World(), outside = outside
        var configuration = world.configuration("Mac")
        configuration.faceFinder = TextFinder()
        configuration.tagger = TextTagger()
        let library = try await world.start(configuration)
        try await library.perform(.setFindsFaces(true))
        for name in 1...110 { outside.put("\(name)", [.original: "photo dog ada:\(name)"]) }
        // From the 31st on, every download fails, and 20 of those in a row end
        // the import. Up to three that take longer can come in between.
        if !isStopped { for name in 31...110 { outside.failures["\(name)/L0/001" + OutsideFile.Part.original.rawValue] = LibraryError.notReachable } }
        let run = Task {
            for try await progress in library.importPhotos(outside.contents, from: outside, album: nil) where isStopped && progress.done >= 5 { return }
        }
        if isStopped { try await run.value } else { await #expect(throws: LibraryError.self) { try await run.value } }
        // One that was stopped still puts away what it was at.
        await library.lastImport?.value
        await library.looking.finish()
        let state = await library.state()
        #expect(state.photos.count >= 5 && state.photos.count < 110)
        #expect(state.photos.allSatisfy { $0.faces.count == 1 && $0.tags == ["Animals/Dog"] })
        #expect(state.faceFinding.look == LookState(done: state.photos.count) && state.tagging.look == LookState(done: state.photos.count))
    }

    /// Faces wait when the person asks for them later.
    @Test func countsWhatWaitsForTagsAndFacesApart() async throws {
        let world = try World(), finder = HeldFinder()
        var configuration = world.configuration("Mac")
        configuration.tagger = TextTagger()
        configuration.faceFinder = finder
        let library = try await world.start(configuration)
        for name in ["1", "2"] { outside.put(name, [.original: "photo dog ada:\(name)"]) }
        try await library.bring(outside)
        await library.looking.finish()
        try await library.perform(.setFindsFaces(true))
        #expect(await library.state().tagging == Tagging(isOn: true, look: LookState(done: 2)))
        #expect(await library.state().faceFinding.look.waiting == 2)
        finder.release()
        await library.looking.finish()
        #expect(await library.state().faceFinding.look.waiting == 0)
    }

    @Test func editsThatComeChangeAndGo() async throws {
        outside.put("1", [.original: "photo one"])
        try await mac.bring(outside)
        func edit(_ name: String, _ time: Double) {
            outside.put("1", [.original: "photo one", .edited: "photo one, \(name)", .recipe: name]) { $0.edited = Date(timeIntervalSince1970: time) }
        }
        edit("warm", 1_790_500_000)
        #expect(try await mac.bring(outside).updated == 1)
        var photo = try await mac.photo("IMG_1.HEIC")
        #expect(photo.edits.count == 1)
        #expect(try await mac.text(photo.id, photo.shownEdit) == "thumb of photo one, warm")
        // The other app says it's later, but the edit is the same.
        edit("warm", 1_790_500_009)
        _ = outside.takeCopied()
        #expect(try await mac.bring(outside).kept.isEmpty)
        #expect(outside.takeCopied() == ["1/L0/001recipe"])
        #expect(try await mac.photo("IMG_1.HEIC") == photo)
        edit("cold", 1_790_600_000)
        try await mac.bring(outside)
        photo = try await mac.photo("IMG_1.HEIC")
        #expect(photo.edits.count == 2)
        #expect(try await mac.text(photo.id, photo.shownEdit) == "thumb of photo one, cold")
        // Back to the original.
        outside.put("1", [.original: "photo one"])
        #expect(try await mac.bring(outside).updated == 1)
        #expect(try await mac.photo("IMG_1.HEIC").shownEdit == nil)
        // An edit made here stays.
        try await mac.perform(.saveEdit(photo.id, EditSteps(mono: .init()), base: nil))
        let own = try await mac.photo("IMG_1.HEIC").shownEdit
        edit("bright", 1_790_700_000)
        #expect(try await mac.bring(outside).kept == ["IMG_1.HEIC"])
        #expect(try await mac.photo("IMG_1.HEIC").shownEdit == own)
        #expect(try await mac.bring(outside).kept.isEmpty)
    }

    @Test func theSamePhotoTwice() async throws {
        outside.put("1", [.original: "photo one"]) { $0.tags = ["A"] }
        outside.put("2", [.original: "photo one"]) { $0.tags = ["B"] }
        outside.put("3", [.original: "photo one", .edited: "photo one, warm", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        outside.albums = [OutsideAlbum(id: "a", name: "A", photos: ["2/L0/001"]), OutsideAlbum(id: "b", name: "B", photos: ["3/L0/001", "1/L0/001"])]
        let progress = try await mac.bring(outside)
        #expect(progress.added == 2 && progress.matched == 1 && progress.updated == 0 && progress.failed.isEmpty)
        let state = await mac.state(), plain = try #require(state.photos.first { $0.shownEdit == nil }), edited = try #require(state.photos.first { $0.shownEdit != nil })
        #expect(state.photos.count == 2 && plain.tags == ["A", "B"])
        #expect(state.albums.map(\.photos) == [[plain.id], [edited.id, plain.id]])
        let again = try await mac.bring(outside)
        #expect(again.updated == 0 && again.matched == 0)
        #expect(try await mac.compare(outside).isComplete)
    }

    @Test func aPhotoThatCameAsAFile() async throws {
        let id = try #require(try await mac.add(world.file("beach.heic", "photo one")).added.first)
        try await mac.perform(.setCaption(id, "Mine"))
        outside.put("1", [.original: "photo one", .edited: "photo one, warm", .recipe: "warm"]) {
            $0.caption = "Theirs"
            $0.isFavorite = true
            $0.edited = Date(timeIntervalSince1970: 1_790_500_000)
        }
        let progress = try await mac.bring(outside)
        #expect(progress.matched == 1 && progress.updated == 0 && progress.kept == ["IMG_1.HEIC"])
        let state = await mac.state(), photo = try #require(state.photos.first)
        #expect(state.photos.count == 1 && photo.id == id && photo.caption == "Mine" && photo.isFavorite && photo.shownEdit != nil)
    }

    @Test func whatIsDeletedHereStaysAway() async throws {
        outside.put("1", [.original: "photo one"])
        outside.put("2", [.original: "photo two"])
        try await mac.bring(outside)
        let one = try await mac.photo("IMG_1.HEIC").id, two = try await mac.photo("IMG_2.HEIC").id
        try await mac.perform(.trash([one]))
        try await mac.perform(.erase([two]))
        outside.change("1") { $0.caption = "New" }
        let progress = try await mac.bring(outside)
        #expect(progress.deleted == 2 && progress.added == 0)
        let state = await mac.state()
        #expect(state.photos.map(\.id) == [one] && state.photos[0].trashed != nil && state.photos[0].caption == "")
        let check = try await mac.compare(outside)
        #expect(check.deleted == 1 && check.missing == ["IMG_2.HEIC"])
    }

    @Test func oneBadPhotoDoesNotStopTheOthers() async throws {
        outside.put("1", [.original: "not a picture"])
        outside.put("2", [.original: "photo two"])
        outside.put("3", [.original: "photo three", .edited: "broken", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        outside.put("4", [.original: "photo four"])
        outside.failures = ["4/L0/001original": LibraryError.notReachable]
        let progress = try await mac.bring(outside)
        #expect(progress.done == 4 && progress.added == 2)
        #expect(progress.failed.map(\.name).sorted() == ["IMG_1.HEIC", "IMG_3.HEIC", "IMG_4.HEIC"])
        #expect(try await mac.compare(outside).missing == ["IMG_1.HEIC", "IMG_4.HEIC"])
        // Later both work.
        outside.failures = [:]
        outside.put("3", [.original: "photo three", .edited: "photo three, warm", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        let again = try await mac.bring(outside)
        #expect(again.added == 1 && again.updated == 1 && again.failed.map(\.name) == ["IMG_1.HEIC"])
        #expect(try await mac.photo("IMG_3.HEIC").shownEdit != nil)
    }

    @Test func stopsBeforeTheDiskIsFull() async throws {
        let world = try World()
        var configuration = world.configuration("Mac")
        let free = Room()
        configuration.freeSpace = { _ in free.bytes }
        configuration.reservedSpace = 1000
        let mac = try await world.start(configuration)
        for number in 10..<30 { outside.put("\(number)", [.original: "photo \(number)"]) }
        outside.onCopy = { _ in free.bytes -= 1000 }
        free.bytes = 8000
        await #expect(throws: LibraryError.self) { try await mac.bring(outside) }
        let count = await mac.imported(from: outside.contents).count
        #expect(count > 0 && count < 20)
        free.bytes = 1_000_000
        #expect(try await mac.bring(outside).failed.isEmpty)
        #expect(await mac.state().photos.count == 20)
    }

    @Test func stopsWhenNothingCanBeDownloaded() async throws {
        for number in 100..<200 {
            outside.put("\(number)", [.original: "photo \(number)"])
            outside.failures["\(number)/L0/001original"] = LibraryError.notReachable
        }
        await #expect(throws: LibraryError.self) { try await mac.bring(outside) }
        #expect(outside.takeCopied().isEmpty)
    }

    @Test func findsDamage() async throws {
        outside.put("1", [.original: "photo one"])
        outside.put("2", [.original: "photo two"])
        outside.albums = [OutsideAlbum(id: "a", name: "A", photos: ["1/L0/001", "2/L0/001"])]
        try await mac.bring(outside)
        let id = try await mac.photo("IMG_1.HEIC").id, blob = try #require(await mac.entryIfThere(id)?.blobs["original"])
        let folder = world.folder.appendingPathComponent("Mac/blobs")
        let engine = mac.engine
        #expect(engine.isOnDevice(blob))
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let file = folder.appendingPathComponent(name)
            if try await engine.read(blob).count == 9 {
                let old = try Data(contentsOf: file)
                try Data(old.map { ~$0 }).write(to: file)
                if (try? await engine.read(blob)) != nil { try old.write(to: file) } else { break }
            }
        }
        let check = try await mac.compare(outside)
        #expect(check.damaged == ["IMG_1.HEIC"] && check.good == 1 && !check.isComplete)
    }

    @Test func saysWhichPhotosFailed() async throws {
        outside.put("1", [.original: "not a picture"])
        outside.put("2", [.original: "photo two"])
        outside.put("3", [.original: "photo three", .edited: "broken", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        #expect(try await mac.bring(outside).failedPhotos == ["1/L0/001", "3/L0/001"])
    }

    @Test func aPhotoIsBackedUpOnceAllOfItIsInTheStore() async throws {
        outside.put("1", [.original: "photo one", .live: "live one", .edited: "photo one, warm", .editedLive: "live one, warm", .recipe: "warm"]) {
            $0.edited = Date(timeIntervalSince1970: 1_790_500_000)
        }
        outside.put("2", [.original: "photo two"])
        outside.put("3", [.original: "photo three", .edited: "broken", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        outside.put("4", [.original: "photo four"])
        try await mac.bring(outside)
        func backedUp(comparing: Bool = true) async throws -> Set<String> {
            Set(try await mac.backedUp(from: outside.contents, comparing: comparing ? outside : nil).map { String($0.prefix(1)) })
        }
        #expect(try await backedUp(comparing: false).isEmpty)
        try await mac.sync()
        #expect(try await backedUp(comparing: false) == ["1", "2", "4"])
        #expect(try await backedUp() == ["1", "2", "4"])

        // One changed there since, one is deleted here, and one has another
        // original now.
        outside.change("1") { $0.caption = "New" }
        try await mac.perform(.trash([try await mac.photo("IMG_2.HEIC").id]))
        outside.put("4", [.original: "photo four, finished"])
        try await mac.sync()
        #expect(try await backedUp(comparing: false) == ["4"])
        #expect(try await backedUp().isEmpty)
        outside.put("4", [.original: "photo four"])
        #expect(try await backedUp() == ["4"])
        // Its original may be only in the store.
        try await mac.setKeepsOriginals(false)
        #expect(try await mac.freeUpSpace() > 0)
        #expect(try await backedUp() == ["4"])
    }

    /// The person's own edit stays on top, and the other app's doesn't come.
    @Test func aPhotoWithAnotherEditThereIsNotBackedUp() async throws {
        outside.put("1", [.original: "photo one"])
        try await mac.bring(outside)
        try await mac.perform(.saveEdit(try await mac.photo("IMG_1.HEIC").id, EditSteps(mono: .init()), base: nil))
        outside.put("1", [.original: "photo one", .edited: "photo one, warm", .recipe: "warm"]) { $0.edited = Date(timeIntervalSince1970: 1_790_500_000) }
        try await mac.bring(outside)
        try await mac.sync()
        #expect(try await mac.backedUp(from: outside.contents, comparing: outside).isEmpty)
    }

    /// The folder may be on the same device.
    @Test func nothingIsBackedUpInAFolder() async throws {
        var setup = world.configuration("Phone", .phone)
        let places = SyncPlaceStore(cloud: nil, folderName: LibraryConfiguration.placeName, reach: LocalFolderReach(), defaults: try world.defaults())
        try places.tryFolder(world.folder)
        try places.makeFolder()
        places.keep()
        setup.store = places
        let phone = try await world.start(setup)
        outside.put("1", [.original: "photo one"])
        try await phone.bring(outside)
        try await phone.sync()
        #expect(try await phone.engine.blobsToUpload().isEmpty)
        #expect(try await phone.backedUp(from: outside.contents, comparing: nil).isEmpty)
        await phone.close()
    }

    @Test func nothingIsBackedUpWithoutSync() async throws {
        let alone = try await world.open("Phone")
        outside.put("1", [.original: "photo one"])
        try await alone.bring(outside)
        #expect(try await alone.backedUp(from: outside.contents, comparing: nil).isEmpty)
    }

    @Test func noFilesStayBehind() async throws {
        outside.put("1", [.original: "photo one"])
        try await mac.bring(outside)
        // Other tests import at the same time, so only this import's folder counts.
        let folder = try #require(outside.places.first?.pathComponents.first { $0.hasPrefix("LocalGallery-import-") })
        #expect(!FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent(folder).path))
    }
}

private final class Room: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0
    var bytes: Int64 { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
}
