import Crypto
import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Sees two alike photos in each burst of them, by the number in their text.
private struct NumberTagger: PhotoTagger {
    let version = 1, cluesVersion = 1

    func clues(in picture: Data) async throws -> Clues {
        let number = String(decoding: picture, as: UTF8.self).split(separator: " ").compactMap { Double($0) }.first ?? 0
        return Clues(version: 1, labels: ["n\(Int(number))"], numbers: [Float(cos(number)), Float(sin(number))])
    }

    func tags(for clues: Clues) async throws -> [String] { ["Objects/Dog"] }
}

@Suite struct KeptCatalogTests {
    private let world: World
    init() throws { world = try World() }

    private func configuration(_ name: String, _ kind: Device.Kind = .mac) -> LibraryConfiguration {
        var configuration = world.configuration(name, kind)
        configuration.tagger = NumberTagger()
        configuration.faceFinder = TextFinder()
        configuration.version = "1"
        return configuration
    }

    private func file(of library: SyncedLibrary) async -> URL { KeptCatalog.file(of: await library.configuration.folder) }

    private func rest(_ library: SyncedLibrary) async {
        await library.looking.finish()
        await library.sorting.finish()
        await library.grouping.finish()
    }

    /// Opens it once more, and compares what it starts with with what the
    /// documents say.
    private func reopen(_ library: SyncedLibrary, _ comment: Comment? = nil) async throws -> SyncedLibrary {
        let configuration = await library.configuration
        await library.close()
        let engine = try SyncEngine(app: Layout.app, folder: configuration.folder, store: configuration.store, secrets: configuration.secrets,
                                    deviceName: configuration.deviceName, deviceKind: SyncedLibrary.text(configuration.deviceKind), usesEnclave: false,
                                    clock: configuration.now)
        let again = try await SyncedLibrary(engine: engine, configuration: configuration)
        #expect(await again.keptAt != nil, comment)
        await rest(again)
        let kept = await again.catalog, state = await again.state()
        try await again.load()
        await rest(again)
        #expect(await again.catalog == kept, comment)
        #expect(await again.state() == state, comment)
        return again
    }

    @Test func startsWithWhatChangedSince() async throws {
        var mac = try await world.start(configuration("Mac")), phone = try await world.join(configuration("Phone", .phone), to: mac)
        var photos: [String] = []
        for number in [1, 1, 1, 4, 4, 5] { photos += try await mac.add(world.file("\(photos.count).jpg", "photo \(number) at \(photos.count) ada")).added }
        try #require(photos.count == 6)
        let album = Album.newID(), ada = Person.newID(), ben = Person.newID(), face = Face.newID(), area = FaceArea(x: 0.2, y: 0.2, width: 0.3, height: 0.4)
        let changes: [LibraryChange] = [
            .setFindsFaces(true), .setFavorite([photos[0]], true), .setCaption(photos[1], "Rome"), .setPlace(photos[1], Place(latitude: 41.9, longitude: 12.5)),
            .setTaken(photos[2], CaptureDate(text: "2020-07-01T12:00:00+02:00")), .saveEdit(photos[0], EditSteps(crop: .init(x: 0, y: 0, width: 1, height: 0.5), mono: .init()), base: nil),
            .makeAlbum(id: album, name: "Rome", kind: .album, parent: nil), .addToAlbum(album, [photos[1], photos[0]]), .setAlbumCover(album, photos[0]),
            .addPerson([photos[0]], .new(id: ada, name: "Ada")), .addFace(photos[3], id: face, area, .new(id: ben, name: "Ben", contact: ContactLink(id: "1", name: "Ben B"))),
            .setPersonFeatured(ada, true), .addTag([photos[4]], "Food/Cake"), .mergePeople(into: ada, from: ben), .setMemoriesHidden(["on/12-23"], true),
            .trash([photos[5]]), .erase([photos[5]]), .deleteAlbum(album),
        ]
        for (index, change) in changes.enumerated() {
            world.clock.advance(1)
            // One is written down before the change, the other after some of them.
            if index % 4 == 0 { await mac.keep() }
            let isOnMac = index % 2 == 0
            try await (isOnMac ? mac : phone).perform(change)
            try await world.settle(mac, phone)
            await rest(mac)
            await rest(phone)
            if index % 4 == 2 { await phone.keep() }
            guard index % 3 == 0 else { continue }
            mac = try await reopen(mac, "\(change)")
            phone = try await reopen(phone, "\(change)")
        }
        mac = try await reopen(mac)
        phone = try await reopen(phone)
        let state = await phone.state()
        #expect(state.photos.count == 5 && state.photos == state.photos.filter { !$0.tags.isEmpty } && !state.similar.isEmpty)
    }

    /// Two devices changed the same at once, which is what the file holds the
    /// most about.
    @Test func keepsQuestions() async throws {
        let mac = try await world.start(configuration("Mac")), phone = try await world.join(configuration("Phone", .phone), to: mac)
        let photo = try #require(try await mac.add(world.file("a.jpg", "photo 1")).added.first), album = Album.newID(), ada = Person.newID()
        try await mac.perform(.makeAlbum(id: album, name: "Rome", kind: .album, parent: nil))
        try await mac.perform(.addPerson([photo], .new(id: ada, name: "Ada")))
        try await world.settle(mac, phone)
        try await world.atOnce {
            for change in [LibraryChange.setCaption(photo, "one"), .deleteAlbum(album), .renamePerson(ada, "Ada A"), .saveEdit(photo, EditSteps(mono: .init()), base: nil)] {
                try await mac.perform(change)
            }
            try await mac.sync()
        } _: {
            for change in [LibraryChange.setCaption(photo, "two"), .renameAlbum(album, "Roma"), .renamePerson(ada, "Ada B"), .saveEdit(photo, EditSteps(light: .init(exposure: 0.5)), base: nil)] {
                try await phone.perform(change)
            }
            try await phone.sync()
        }
        try await world.settle(mac, phone)
        await rest(mac)
        let reviews = await mac.state().reviews
        #expect(reviews.count == 4)
        await mac.keep()
        #expect(try await reopen(mac).state().reviews == reviews)
    }

    @Test func findsFilesThatWentMeanwhile() async throws {
        let mac = try await world.start(configuration("Mac")), id = try #require(try await mac.add(world.file("a.jpg", "photo 1")).added.first)
        try await mac.sync()
        await mac.keep()
        let original = try #require(await mac.catalog.photos[id]?.blobs["original"])
        let configuration = await mac.configuration, blobs = configuration.folder.appendingPathComponent("blobs"), folder = try FileManager.default.contentsOfDirectory(atPath: blobs.path)
        await mac.close()
        for name in folder { try FileManager.default.removeItem(at: blobs.appendingPathComponent(name)) }
        let again = try await SyncedLibraryOpener(configuration).open()
        for _ in 0..<500 where await again.state().photos.first?.onDevice != [] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await again.state().photos.first?.onDevice == [])
        #expect(!again.engine.isOnDevice(original))
        #expect(try await again.text(id) == "thumb of photo 1")
    }

    /// Another version of the app reads everything, and shows what it had
    /// meanwhile.
    @Test func readsEverythingAfterAnUpdate() async throws {
        let mac = try await world.start(configuration("Mac")), id = try #require(try await mac.add(world.file("a.jpg", "photo 1")).added.first)
        // As if the version before had taken the name for something else.
        var entry = try #require(await mac.catalog.photos[id])
        entry.photo.name = "old.jpg"
        await mac.keep()
        var configuration = await mac.configuration
        let file = await file(of: mac), key = try SealedShelf(of: configuration.folder, secrets: configuration.secrets).key
        var kept = try #require(await KeptCatalog.read(from: file, key: key))
        await mac.close()
        kept.catalog.photos[id] = entry
        try await kept.write(to: file, key: key)
        let same = try await SyncedLibraryOpener(configuration).open()
        #expect(await same.state().photos.map(\.name) == ["old.jpg"])
        await same.close()
        configuration.version = "2"
        let new = try await SyncedLibraryOpener(configuration).open()
        for _ in 0..<500 where await new.state().photos.first?.name != "a.jpg" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await new.state().photos.map(\.name) == ["a.jpg"])
        // It's written down at once, so that the next start doesn't do it again.
        for _ in 0..<500 where await KeptCatalog.read(from: file, key: key)?.version != "2" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await KeptCatalog.read(from: file, key: key)?.version == "2")
    }

    /// The file is from when the library was still empty.
    @Test func doesntWaitWhenMostIsNew() async throws {
        let mac = try await world.start(world.configuration("Mac")), file = await file(of: mac), key = try #require(await mac.catalogKey)
        await mac.keep()
        func kept(after count: Int) async throws -> Int? {
            let from = await mac.catalog.photos.count
            for number in from..<(from + count) { _ = try await mac.add(world.file("\(number).jpg", "photo \(number)")) }
            await mac.keepSometimes()
            await mac.keeping.finish()
            return await KeptCatalog.read(from: file, key: key)?.catalog.photos.count
        }
        #expect(try await kept(after: 5) == 0)
        let first = try #require(try await kept(after: 115))
        #expect(first >= 50)
        // Now a few are few again, until the person leaves.
        await mac.keep()
        #expect(try await kept(after: 5) == 120)
    }

    /// The limit is only there to end two reads that go on without end. The test
    /// takes a second by itself, and much longer beside all others.
    @Test(.timeLimit(.minutes(5))) func keepsWhileItReadsAndChanges() async throws {
        let mac = try await world.start(world.configuration("Mac"))
        for number in 0..<30 { try world.file("photos/\(number).jpg", "photo \(number)") }
        let photos = try await mac.add(world.folder.appendingPathComponent("files/photos")).added
        async let reading: Void = { for _ in 0..<3 { try await mac.load() } }()
        async let keeping: Void = { for _ in 0..<3 { await mac.keep() } }()
        for photo in photos { try await mac.perform(.setCaption(photo, "of " + photo)) }
        try await reading
        await keeping
        #expect(await mac.state().photos.allSatisfy { $0.caption == "of " + $0.id })
        await mac.keep()
        #expect(try await reopen(mac).state().photos.allSatisfy { $0.caption == "of " + $0.id })
    }

    @Test func opensWithoutAFileOrWithADamagedOne() async throws {
        let mac = try await world.start(configuration("Mac"))
        #expect(try await mac.add(world.file("a.jpg", "photo 1")).added.count == 1)
        await mac.keep()
        let state = await mac.state(), configuration = await mac.configuration, file = await file(of: mac), whole = try Data(contentsOf: file)
        await mac.close()
        var changed = whole
        changed[changed.count - 5] ^= 1
        for content in [nil, Data(), Data([1]), whole.prefix(whole.count / 2), whole + [0], changed, Data(repeating: 0xFF, count: 5000)] {
            try? FileManager.default.removeItem(at: file)
            try content?.write(to: file)
            let library = try await SyncedLibraryOpener(configuration).open()
            #expect(await library.state().photos == state.photos)
            await library.close()
        }
        // Nothing in it can be read.
        #expect(!String(decoding: whole, as: UTF8.self).contains("a.jpg") && whole.range(of: Data("photo".utf8)) == nil)
        // Another library's file is of no use here.
        let other = try await world.first("Other")
        await other.keep()
        #expect(try Data(contentsOf: await self.file(of: other)).isEmpty == false)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: await self.file(of: other), to: file)
        #expect(try await SyncedLibraryOpener(configuration).open().state().photos == state.photos)
    }

    private struct Sample: Codable, Equatable {
        enum Kind: String, Codable { case a, b }
        struct Inner: Codable, Equatable { var kind: Kind?, x: Double, list: [Int], pairs: [String: [String: Bool]] }
        var number: Int, big: Int64, flag: Bool, text: String?, missing: String?, date: Date, data: Data, set: Set<String>
        var inner: Inner, inners: [String: Inner], byPlace: [FaceRef: String]
    }

    private struct Longer: Codable { var number: Int, big: Int64, flag: Bool, more: Int }
    private struct Shorter: Codable { var number: Int, big: Int64 }
    private struct Optionals: Codable, Equatable { var number: Int, more: Int?, big: Int64, text: String? }

    @Test func codesWhatTypesHold() throws {
        let inner = Sample.Inner(kind: .b, x: -0.1, list: [0, -1, 127, 128, .max, .min], pairs: ["": [:], "é": ["a": true, "b": false]])
        let sample = Sample(number: -300, big: .min, flag: true, text: "ü 🙂", missing: nil, date: Date(timeIntervalSinceReferenceDate: 1.5), data: Data([0, 255]), set: ["x", "y"],
                            inner: inner, inners: ["blob.p": inner, "q": .init(kind: nil, x: .infinity, list: [], pairs: [:])], byPlace: [FaceRef(photo: "p", face: "f"): "z"])
        let data = try CompactCoding.encode([sample, sample])
        #expect(try CompactCoding.decode([Sample].self, from: data) == [sample, sample])
        for end in 0..<data.count { #expect(throws: (any Error).self) { try CompactCoding.decode([Sample].self, from: data.prefix(end)) } }

        // Fields that came or went since.
        let short = try CompactCoding.encode(Shorter(number: 1, big: 2)), long = try CompactCoding.encode(Longer(number: 1, big: 2, flag: true, more: 3))
        #expect(throws: (any Error).self) { try CompactCoding.decode(Longer.self, from: short) }
        #expect(throws: (any Error).self) { try CompactCoding.decode(Shorter.self, from: long) }
        #expect(try CompactCoding.decode(Optionals.self, from: short) == Optionals(number: 1, more: nil, big: 2, text: nil))
    }
}
