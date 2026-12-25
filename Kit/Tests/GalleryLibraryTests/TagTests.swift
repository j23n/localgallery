import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Sees what a photo's text says after `shows`.
final class TextTagger: PhotoTagger, @unchecked Sendable {
    let version: Int, cluesVersion: Int
    /// The tag for each word.
    private let list: [String: String]
    private let lock = NSLock()
    private var looks = 0
    var count: Int { lock.withLock { looks } }

    init(version: Int = 1, cluesVersion: Int = 1, _ list: [String: String] = ["dog": "Animals/Dog", "cat": "Animals/Cat", "beach": "Nature/Beach"]) {
        self.version = version
        self.cluesVersion = cluesVersion
        self.list = list
    }

    func clues(in picture: Data) async throws -> Clues {
        lock.withLock { looks += 1 }
        let words = String(decoding: picture, as: UTF8.self).split(separator: " ").map(String.init)
        guard !words.contains("broken") else { throw LibraryError.failed("It’s broken.") }
        return Clues(version: cluesVersion, labels: words, numbers: [0.6, -0.8, 0])
    }

    func tags(for clues: Clues) async throws -> [String] { Set(clues.labels.compactMap { list[$0] }).sorted() }
}

/// Why a device shouldn't look, as a test says.
final class Rest: @unchecked Sendable {
    private let lock = NSLock()
    private var current: LookPause? = .lowPower
    var pause: LookPause? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

@Suite struct TagTests {
    private let world: World
    init() throws { world = try World() }

    private static let dog = "Animals/Dog", cat = "Animals/Cat", beach = "Nature/Beach"

    private func device(_ name: String, _ kind: Device.Kind, _ tagger: TextTagger?) -> LibraryConfiguration {
        var configuration = world.configuration(name, kind)
        configuration.tagger = tagger
        return configuration
    }

    private func first(_ tagger: TextTagger?) async throws -> SyncedLibrary {
        try await world.start(device("Mac", .mac, tagger))
    }

    @Test func aNewPhotoGetsTagsOnce() async throws {
        let tagger = TextTagger(), phoneTagger = TextTagger()
        let mac = try await first(tagger)
        let phone = try await world.join(device("Phone", .phone, phoneTagger), to: mac)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog structure beach")).added.first)
        await mac.looking.finish()
        let photo = try #require(await mac.state().photos.first)
        #expect(photo.tags == [Self.dog, Self.beach] && photo.foundTags == [Self.dog, Self.beach])
        #expect(tagger.count == 1)
        #expect(await mac.state().tagging == Tagging(isOn: true, look: LookState(done: 1)))

        // The other device gets them, and doesn't look itself.
        try await world.settle(mac, phone)
        await phone.startLooking()
        await phone.looking.finish()
        #expect(await phone.state().photos.first?.foundTags == [Self.dog, Self.beach])
        #expect(phoneTagger.count == 0)

        // What the person says counts more, on both.
        try await phone.perform(.removeTag([id], Self.beach))
        try await phone.perform(.addTag([id], Self.dog))
        try await world.settle(phone, mac)
        for library in [mac, phone] {
            let photo = try #require(await library.state().photos.first)
            #expect(photo.tags == [Self.dog] && photo.foundTags.isEmpty)
        }
    }

    @Test func photosFromBeforeGetTagsLater() async throws {
        let mac = try await first(nil)
        for (name, text) in [("a.jpg", "photo dog"), ("b.jpg", "photo cat"), ("c.jpg", "photo broken"), ("d.jpg", "photo of nothing")] {
            _ = try await mac.add(world.file(name, text))
        }
        #expect(await mac.state().photos.allSatisfy { $0.tags.isEmpty })
        #expect(await mac.state().tagging.look.waiting == 0)
        let tagger = TextTagger()
        let phone = try await world.join(device("Phone", .phone, tagger), to: mac)
        try await world.settle(mac, phone)
        await phone.startLooking()
        await phone.looking.finish()
        func tags(_ library: SyncedLibrary) async -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: await library.state().photos.map { ($0.name, $0.tags) })
        }
        let wanted = ["a.jpg": [Self.dog], "b.jpg": [Self.cat], "c.jpg": [], "d.jpg": []]
        #expect(await tags(phone) == wanted)
        #expect(await phone.state().tagging.look.waiting == 0)
        #expect(tagger.count == 4)
        try await world.settle(phone, mac)
        #expect(await tags(mac) == wanted)
    }

    /// The app found a tag on one device while the person deleted the photo
    /// or removed the tag on another.
    @Test func theAppNeverWins() async throws {
        let mac = try await first(nil)
        let kept = try #require(try await mac.add(world.file("a.jpg", "photo dog cat")).added.first)
        let gone = try #require(try await mac.add(world.file("b.jpg", "photo dog")).added.first)
        try await mac.perform(.addTag([kept], Self.dog))
        let phone = try await world.join(device("Phone", .phone, TextTagger()), to: mac)
        try await world.settle(mac, phone)
        try await world.atOnce {
            try await mac.perform(.removeTag([kept], Self.dog))
            try await mac.perform(.trash([gone]))
            try await mac.sync()
        } _: {
            await phone.startLooking()
            await phone.looking.finish()
            try await phone.sync()
        }
        try await world.settle(mac, phone)
        for library in [mac, phone] {
            let state = await library.state()
            #expect(state.photos.first { $0.id == kept }?.tags == [Self.cat])
            #expect(state.photos.first { $0.id == gone }?.trashed != nil)
            #expect(state.reviews.isEmpty)
        }
    }

    @Test func turnedOffItHidesWhatItFound() async throws {
        let tagger = TextTagger(), mac = try await first(tagger)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog")).added.first)
        try await mac.perform(.addTag([id], "Trips"))
        try await mac.perform(.setFindsTags(false))
        _ = try await mac.add(world.file("b.jpg", "photo cat"))
        await mac.looking.finish()
        #expect(tagger.count == 1)
        #expect(await Set(mac.state().photos.flatMap(\.tags)) == ["Trips"])
        #expect(await mac.state().tagging == Tagging(isOn: false, look: LookState(done: 1)))
        try await mac.perform(.setFindsTags(true))
        await mac.looking.finish()
        #expect(await Set(mac.state().photos.flatMap(\.tags)) == ["Trips", Self.dog, Self.cat])
    }

    @Test func aResetFindsTagsAnewAndKeepsThePersonsOwn() async throws {
        let tagger = TextTagger(), mac = try await first(tagger), phone = try await world.join(device("Phone", .phone, nil), to: mac)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog cat")).added.first)
        try await mac.perform(.removeTag([id], Self.cat))
        try await mac.perform(.addTag([id], "Trips"))
        try await world.settle(mac, phone)
        // A device that can't look forgets them too.
        try await phone.perform(.resetTags(.found))
        #expect(await phone.state().photos.first?.tags == ["Trips"])
        #expect(tagger.count == 1)

        try await world.settle(phone, mac)
        await mac.startLooking()
        await mac.looking.finish()
        #expect(tagger.count == 2)
        #expect(try await clues(mac) == 1)
        try await world.settle(mac, phone)
        for library in [mac, phone] {
            let photo = try #require(await library.state().photos.first)
            #expect(photo.tags == [Self.dog, "Trips"] && photo.foundTags == [Self.dog])
            #expect(await library.state().tagging.look == LookState(done: 1))
        }
        // A new photo is of the same round.
        _ = try await mac.add(world.file("b.jpg", "photo beach"))
        await mac.looking.finish()
        #expect(tagger.count == 3)
        #expect(await mac.state().photos.first { $0.name == "b.jpg" }?.tags == [Self.beach])
    }

    @Test func aFullResetForgetsThePersonsTagsToo() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog cat")).added.first)
        try await mac.perform(.removeTag([id], Self.cat))
        try await mac.perform(.addTag([id], "Trips"))
        try await mac.perform(.resetTags(.everything))
        await mac.looking.finish()
        #expect(await mac.state().photos.first?.tags == [Self.cat, Self.dog])
        #expect(await mac.state().photos.first?.foundTags == [Self.cat, Self.dog])

        // Turned off, it finds nothing until it's on again.
        try await mac.perform(.setFindsTags(false))
        try await mac.perform(.resetTags(.found))
        try await mac.perform(.setFindsTags(true))
        #expect(await mac.state().photos.first?.tags == [])
        await mac.looking.finish()
        #expect(await mac.state().photos.first?.tags == [Self.cat, Self.dog])
    }

    /// The device decides, until the person wants it to go on.
    @Test func waitsWhileTheDeviceRests() async throws {
        let rest = Rest(), tagger = TextTagger()
        let mac = try await first(nil)
        for name in ["a", "b"] { _ = try await mac.add(world.file("\(name).jpg", "photo dog \(name)")) }
        _ = try await mac.add(world.file("c.jpg", "photo broken"))
        var configuration = device("Phone", .phone, tagger)
        configuration.lookPause = { rest.pause }
        let phone = try await world.join(configuration, to: mac)
        try await world.settle(mac, phone)
        func look() async -> LookState {
            await phone.startLooking()
            await phone.looking.finish()
            return await phone.state().tagging.look
        }

        #expect(await look() == LookState(ready: 3, pause: .lowPower))
        rest.pause = .tooHot
        await phone.resumeLooking()
        #expect(await look() == LookState(ready: 3, pause: .tooHot))
        #expect(tagger.count == 0)

        rest.pause = .hot
        await phone.resumeLooking()
        #expect(await look() == LookState(done: 2, failed: 1))
        #expect(tagger.count == 3)
        // A look that failed is tried again only when the person asks for it.
        #expect(await look().failed == 1 && tagger.count == 3)
        rest.pause = nil
        await phone.resumeLooking()
        #expect(await look().failed == 1 && tagger.count == 4)
    }

    @Test func aBetterListReplacesOnlyWhatTheAppFound() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog cat beach")).added.first)
        try await mac.perform(.removeTag([id], Self.cat))
        try await mac.perform(.addTag([id], "Trips"))
        try await mac.engine.edit(mac.documentID(id)) { try Tags.note([Self.cat, "Objects/Ball"], version: 2, in: $0) }
        try await mac.refresh([mac.documentID(id)])
        let photo = try #require(await mac.state().photos.first)
        #expect(photo.tags == ["Objects/Ball", "Trips"] && photo.foundTags == ["Objects/Ball"])
    }

    /// How many documents say what was seen on photos.
    private func clues(_ library: SyncedLibrary) async throws -> Int { try await library.engine.entities(kind: Layout.clues).count }

    @Test func aBetterListNeedsNoOtherLook() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog beach castle")).added.first)
        #expect(try await clues(mac) == 1)

        // Another device has a newer app, and no preview yet.
        let better = TextTagger(version: 2, ["dog": "Animals/Dog", "castle": "Places/Historic/Castle"])
        let phone = try await world.join(device("Phone", .phone, better), to: mac)
        await phone.startLooking()
        await phone.looking.finish()
        #expect(await phone.state().photos.first?.foundTags == [Self.dog, "Places/Historic/Castle"])
        #expect(better.count == 0)
        let known = try await phone.clues(of: phone.entry(id))
        #expect(known?.labels.contains("castle") == true && known?.numbers.count == 3)
        #expect(zip(known?.numbers ?? [], [0.6, -0.8, 0]).allSatisfy { abs($0 - $1) < 0.01 })

        // The older app leaves alone what the newer one found.
        try await world.settle(phone, mac)
        await mac.startLooking()
        await mac.looking.finish()
        #expect(await mac.state().photos.first?.foundTags == [Self.dog, "Places/Historic/Castle"])
        #expect(await mac.state().tagging.look.waiting == 0)
    }

    @Test func aBetterModelLooksAgain() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog")).added.first)
        let tagger = TextTagger(version: 2, cluesVersion: 2)
        let phone = try await world.join(device("Phone", .phone, tagger), to: mac)
        try await world.settle(mac, phone)
        await phone.startLooking()
        await phone.looking.finish()
        #expect(tagger.count == 1)
        #expect(try await phone.clues(of: phone.entry(id))?.version == 2)
        // What the old model said is gone, on both.
        try await world.settle(phone, mac)
        for library in [mac, phone] { #expect(try await clues(library) == 1) }
    }

    @Test func cluesGoWithTheirPhoto() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog")).added.first)
        _ = try await mac.add(world.file("b.jpg", "photo cat"))
        try await mac.perform(.trash([id]))
        try await mac.perform(.erase([id]))
        #expect(try await clues(mac) == 1)
    }

    @Test func aNoCountsInAnotherGroup() async throws {
        let mac = try await first(nil)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo")).added.first), document = try await mac.documentID(id)
        func find(_ tags: [String], _ version: Int) async throws {
            try await mac.engine.edit(document) { try Tags.note(tags, version: version, in: $0) }
            try await mac.refresh([document])
        }
        try await find(["Places/Castle", "Places/Bridge", "Nature/Beach"], 1)
        try await mac.perform(.removeTag([id], "Places/Castle"))
        try await mac.perform(.addTag([id], "Places/Bridge"))
        try await find(["Places/Historic/Castle", "Places/City/Bridge", "Nature/Water/Beach"], 2)
        let photo = try #require(await mac.state().photos.first)
        #expect(photo.tags == ["Nature/Water/Beach", "Places/Bridge"] && photo.foundTags == ["Nature/Water/Beach"])
    }
}
