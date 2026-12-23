import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Sees what a photo's text says after `shows`.
final class TextTagger: PhotoTagger, @unchecked Sendable {
    private let lock = NSLock()
    private var looks = 0
    var count: Int { lock.withLock { looks } }

    func labels(in picture: Data) async throws -> [String] {
        lock.withLock { looks += 1 }
        let words = String(decoding: picture, as: UTF8.self).split(separator: " ").map(String.init)
        guard !words.contains("broken") else { throw LibraryError.failed("It’s broken.") }
        return words
    }
}

@Suite struct TagTests {
    private let world: World
    init() throws { world = try World() }

    private static let dog = "Animals/Dog", cat = "Animals/Cat", beach = "Nature/Beach"

    private func opener(_ name: String, _ kind: Device.Kind, _ tagger: TextTagger?) -> SyncedLibraryOpener {
        var configuration = world.configuration(name, kind)
        configuration.tagger = tagger
        return SyncedLibraryOpener(configuration)
    }

    private func first(_ tagger: TextTagger?) async throws -> SyncedLibrary {
        let opener = opener("Mac", .mac, tagger)
        return try await opener.startEmpty(savedCode: opener.newRecoveryCode()) as! SyncedLibrary
    }

    @Test func aNewPhotoGetsTagsOnce() async throws {
        let tagger = TextTagger(), phoneTagger = TextTagger()
        let mac = try await first(tagger)
        let phone = try await world.join(opener("Phone", .phone, phoneTagger), "Phone", to: mac)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog structure beach")).added.first)
        await mac.looking.finish()
        let photo = try #require(await mac.state().photos.first)
        #expect(photo.tags == [Self.dog, Self.beach] && photo.foundTags == [Self.dog, Self.beach])
        #expect(tagger.count == 1)
        #expect(await mac.state().tagging == Tagging(isOn: true, waiting: 0))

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
        #expect(await mac.state().tagging.waiting == 0)
        let tagger = TextTagger()
        let phone = try await world.join(opener("Phone", .phone, tagger), "Phone", to: mac)
        try await world.settle(mac, phone)
        await phone.startLooking()
        await phone.looking.finish()
        func tags(_ library: SyncedLibrary) async -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: await library.state().photos.map { ($0.name, $0.tags) })
        }
        let wanted = ["a.jpg": [Self.dog], "b.jpg": [Self.cat], "c.jpg": [], "d.jpg": []]
        #expect(await tags(phone) == wanted)
        #expect(await phone.state().tagging.waiting == 0)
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
        let phone = try await world.join(opener("Phone", .phone, TextTagger()), "Phone", to: mac)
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
        #expect(await mac.state().tagging == Tagging(isOn: false, waiting: 0))
        try await mac.perform(.setFindsTags(true))
        await mac.looking.finish()
        #expect(await Set(mac.state().photos.flatMap(\.tags)) == ["Trips", Self.dog, Self.cat])
    }

    @Test func aBetterListReplacesOnlyWhatTheAppFound() async throws {
        let mac = try await first(TextTagger())
        let id = try #require(try await mac.add(world.file("a.jpg", "photo dog cat beach")).added.first)
        try await mac.perform(.removeTag([id], Self.cat))
        try await mac.perform(.addTag([id], "Trips"))
        try await mac.engine.edit(mac.documentID(id)) { try Tags.note([Self.cat, "Objects/Ball"], in: $0) }
        try await mac.refresh([mac.documentID(id)])
        let photo = try #require(await mac.state().photos.first)
        #expect(photo.tags == ["Objects/Ball", "Trips"] && photo.foundTags == ["Objects/Ball"])
    }
}

@Test func labelsBecomeTags() {
    #expect(TagNames.tags(for: ["sand_dune", "beagle", "adult_cat", "cat", "structure"]) == ["Animals/Cat", "Animals/Dog", "Nature/Sand Dune"])
    #expect(TagNames.names["deejay"] == "Activities/DJ")
    // Every label is in the list once, and no name is empty.
    #expect(TagNames.names.values.allSatisfy { $0.split(separator: "/").count == 2 && !$0.contains("_") && !$0.contains("=") })
}
