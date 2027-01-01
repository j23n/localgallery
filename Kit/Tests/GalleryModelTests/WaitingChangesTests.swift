import Foundation
import GalleryModel
import Testing

struct WaitingChangesTests {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    /// Newest first, with every kind of thing that a change can touch.
    private func state() -> LibraryState {
        let photos = (0..<300).map { number in
            let faces =
                number % 5 == 0
                ? [Face(id: "f", area: FaceArea(x: 0, y: 0, width: 1, height: 1), person: "person:a", isGuess: true)]
                : []
            return Photo(
                id: "photo:\(number % 7)-\(number)", name: "\(number).jpg", width: 4, height: 3,
                added: date - Double(number / 2) * 86_400, isHidden: number % 11 == 0,
                trashed: number % 13 == 0 ? date : nil, tags: number % 3 == 0 ? ["Food"] : [],
                people: number % 5 == 0 ? ["person:a"] : [], faces: faces)
        }.sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        let ids = photos.filter { $0.trashed == nil }.map(\.id)
        return LibraryState(
            photos: photos,
            albums: [
                Album(id: "album:a", name: "A", parent: "album:f", cover: ids[3], photos: Array(ids.prefix(40))),
                Album(id: "album:f", name: "F", kind: .folder),
            ],
            people: [Person(id: "person:a", name: "Ada")],
            similar: [SimilarGroup(photos: Array(ids[1...3])), SimilarGroup(photos: Array(ids[5...6]))])
    }

    @Test func aChangeStaysUntilTheLibraryHasIt() {
        let state = state()
        let photo = state.photos[4].id
        var changes = WaitingChanges(state)
        func isFavorite() -> Bool { changes.state.photos[4].isFavorite }
        let on = changes.begin(.setFavorite([photo], true), at: date)
        #expect(isFavorite())
        // One from before the change, such as from a sync at the same time.
        changes.receive(state)
        #expect(isFavorite())
        changes.finish(on)
        #expect(isFavorite())

        // The next change is there although the state with the first comes now.
        let off = changes.begin(.setFavorite([photo], false), at: date)
        var made = state
        made.photos[4].isFavorite = true
        changes.receive(made)
        #expect(!isFavorite())
        changes.finish(off)
        changes.receive(state)
        #expect(changes.state == state)
        // From now on, only the library counts.
        changes.receive(made)
        #expect(changes.state == made)
    }

    @Test func aChangeThatFailsGoesAgain() {
        let state = state()
        let ids = [state.photos[1].id, state.photos[2].id]
        var changes = WaitingChanges(state)
        let caption = changes.begin(.setCaption(ids[0], "Lake"), at: date)
        let erased = changes.begin(.erase(ids), at: date)
        #expect(changes.state.photos.count == state.photos.count - 2)
        changes.drop(erased)
        #expect(changes.state.photos[1].caption == "Lake" && changes.state.photos.count == state.photos.count)
        changes.drop(caption)
        #expect(changes.state == state)
        // Only the library can tell what this does.
        _ = changes.begin(.mergePeople(into: "person:a", from: "person:b"), at: date)
        #expect(changes.state == state)
    }

    /// The quick way comes to the same as to work out everything.
    @Test func theIndexFollowsAChange() async throws {
        let state = state()
        let index = await LibraryIndex(state)
        let shown = try #require(state.photos.first { $0.people == ["person:a"] && $0.isBrowsable }).id
        let hidden = try #require(state.photos.first { $0.isHidden }).id
        let some = Array(state.photos[10..<40].map(\.id))
        let quick: [LibraryChange] = [
            .setFavorite([shown], true), .setFavorite(some, true), .setFavorite([hidden], true),
            .setCaption(shown, "Lake"), .setPlace([shown], Place(latitude: 1, longitude: 2)), .setPlaces([shown: Place(latitude: 3, longitude: 4)]), .forgetPlaces([shown]), .showEdit(shown, nil),
        ]
        for change in quick {
            let changed = state.after(change, at: date)
            let after = try #require(changed)
            let quick = index.after(after)
            let new = try #require(quick)
            let whole = await LibraryIndex(after.state)
            #expect(
                new.state == after.state && new.grid == whole.grid && new.months == whole.months
                    && new.years == whole.years, "\(change)")
            #expect(
                new.photosOfPerson == whole.photosOfPerson && new.photosOfFolder == whole.photosOfFolder
                    && new.photoCounts == whole.photoCounts, "\(change)")
            #expect(
                new.albumsByNewest == whole.albumsByNewest && new.guessesOfPerson == whole.guessesOfPerson
                    && new.choices == whole.choices, "\(change)")
            #expect(state.photos.allSatisfy { new.photos[$0.id] == whole.photos[$0.id] }, "\(change)")
        }
        let others: [LibraryChange] = [
            .trash([shown]), .setHidden([shown], true), .addTag([shown], "Lake"),
            .setTaken(shown, CaptureDate(date: date, offset: 0)), .renameAlbum("album:a", "B"),
            .renamePerson("person:a", "B"),
            .setFavorite(state.photos.map(\.id), true), .setFavorite(["photo:gone"], true),
            .setMemoriesHidden(["m"], true),
        ]
        for change in others {
            let changed = state.after(change, at: date)
            let after = try #require(changed)
            #expect(index.after(after) == nil, "\(change)")
        }
    }
}
