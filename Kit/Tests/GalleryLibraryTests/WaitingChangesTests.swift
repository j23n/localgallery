import Foundation
import GalleryModel
@testable import GalleryLibrary
import Testing

/// What the screens show at once is what the library says a moment later.
@Suite struct WaitingChangesTests {
    let world: World
    init() throws { world = try World() }

    /// Without what comes from elsewhere: when it was written down, how much
    /// room it takes, and the date that the library notes itself.
    private func comparable(_ state: LibraryState) -> LibraryState {
        var state = state
        (state.sync, state.tagging, state.faceFinding) = (SyncStatus(), Tagging(), FaceFinding())
        for index in state.photos.indices where state.photos[index].trashed != nil { state.photos[index].trashed = .distantPast }
        return state
    }

    private func expectSame(_ shown: LibraryState, _ state: LibraryState, _ change: Comment) {
        #expect(shown.photos == state.photos, change)
        #expect(shown.albums == state.albums, change)
        #expect(shown.people == state.people, change)
        #expect(shown.similar == state.similar, change)
        #expect((shown.hiddenMemories, shown.reviews, shown.faceGroups) == (state.hiddenMemories, state.reviews, state.faceGroups), change)
    }

    @Test func theLibraryAgrees() async throws {
        var configuration = world.configuration("Mac")
        configuration.tagger = TextTagger()
        let library = try await world.start(configuration)
        var photos: [String] = []
        for number in 0..<8 { photos += try await library.add(world.file("\(number).jpg", "photo dog \(number)")).added }
        await library.looking.finish()
        let ada = Person.newID(), album = Album.newID(), folder = Album.newID(), taken = CaptureDate(date: Date(timeIntervalSince1970: 1_600_000_000), offset: 3600)
        try await library.perform(.makeAlbum(id: folder, name: "F", kind: .folder, parent: nil))
        try await library.perform(.makeAlbum(id: album, name: "A", kind: .album, parent: folder))
        try await library.perform(.addPerson(Array(photos.prefix(4)), .new(id: ada, name: "Ada")))
        try await library.perform(.saveEdit(photos[2], EditSteps(crop: .init(x: 0.1, y: 0, width: 0.3, height: 0.5)), base: nil))
        let edit = try #require(await library.state().photos.first { $0.id == photos[2] }?.shownEdit)
        let found = try #require(await library.state().photos.first { $0.id == photos[0] }?.foundTags.first)

        let changes: [LibraryChange] = [
            .setFavorite([photos[0], photos[1]], true), .setFavorite([photos[1]], false), .addTag(photos, "Lake"), .addTag([photos[0]], found), .removeTag([photos[1], photos[2]], "Lake"),
            .removeTag([photos[3]], found), .setTaken(photos[4], taken), .setTaken(photos[5], nil), .setPlace([photos[0]], Place(latitude: 47.5, longitude: 11)), .setPlace([photos[0]], nil), .setPlaces([photos[0]: Place(latitude: 1, longitude: 2), photos[1]: Place(latitude: 3, longitude: 4)]), .forgetPlaces([photos[1]]), .setTimes([photos[4]: CaptureDate(date: taken.date + 60, offset: 0), photos[5]: taken]),
            .setCaption(photos[0], "Eibsee"), .setCaption(photos[0], ""), .showEdit(photos[2], nil), .showEdit(photos[2], edit),
            .addToAlbum(album, [photos[3], photos[1], photos[6]]), .addToAlbum(album, [photos[1], photos[2]]), .setAlbumCover(album, photos[1]), .renameAlbum(album, "B"),
            .removeFromAlbum(album, [photos[1]]), .setAlbumCover(album, photos[2]), .setPersonCover(ada, photos[3]), .renamePerson(ada, "Ben"), .setPersonFeatured(ada, true),
            .setPersonHidden(ada, true), .setPersonContact(ada, ContactLink(id: "1", name: "Ada L")), .setPersonContact(ada, nil), .setPersonPeopleID(ada, "person:in-people"), .setPersonPeopleID(ada, nil), .setHidden([photos[6]], true), .setHidden([photos[6]], false),
            .setMemoriesHidden(["a", "b"], true), .setMemoriesHidden(["a"], false), .trash([photos[2], photos[3]]), .restore([photos[7]]), .chooseSimilar(keep: [photos[0], photos[6], photos[7]], trash: [photos[1]]),
            .erase([photos[3], photos[6]]),
        ]
        for change in changes {
            // Groups of similar photos come a little later.
            await library.grouping.finish()
            world.clock.advance(1)
            let before = await library.state(), changed = before.after(change, at: world.clock.now), expected = try #require(changed).state
            try await library.perform(change)
            await library.grouping.finish()
            let state = await library.state(), again = state.after(change, at: world.clock.now)
            // The library may have made it when the screens add it once more.
            for var shown in [expected, try #require(again).state] {
                // After these, it looks for similar photos again.
                switch change {
                case .setTaken, .setTimes, .setHidden(_, false): shown.similar = state.similar
                default: break
                }
                expectSame(comparable(shown), comparable(state), "\(change)")
            }
        }
        // Where it goes in its albums, only the library knows.
        try await library.perform(.restore([photos[1], photos[2]]))
        #expect(await library.state().photos.allSatisfy { $0.trashed == nil })
        await library.close()
    }
}
