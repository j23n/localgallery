import Foundation
import GalleryModel
import Testing

/// Trips(Rome 2025(Oslo)) Cats Empty()
private func library() -> LibraryState {
    var state = LibraryState()
    state.albums = [
        Album(id: "cats", name: "Cats", order: "b"), Album(id: "trips", name: "Trips", kind: .folder, order: "a"),
        Album(id: "2025", name: "2025", kind: .folder, parent: "trips", order: "b"), Album(id: "rome", name: "Rome", parent: "trips", order: "a"),
        Album(id: "oslo", name: "Oslo", parent: "2025", order: "a"), Album(id: "empty", name: "Empty", kind: .folder, order: "c"),
    ]
    return state
}

@Test func theTreeHasFoldersInFolders() {
    let tree = library().albumTree()
    #expect(tree.map(\.id) == ["trips", "cats", "empty"])
    #expect(tree[0].children.map(\.id) == ["rome", "2025"])
    #expect(tree[0].children[1].children.map(\.id) == ["oslo"])
}

@Test func aFolderHasThePhotosOfAllAlbumsInIt() async {
    var state = library()
    state.photos = ["1", "2", "3", "4", "hidden"].map { Photo(id: $0, name: $0, width: 4, height: 3, added: .distantPast, isHidden: $0 == "hidden") }
    for (album, ids) in ["rome": ["3", "1", "hidden", "gone"], "oslo": ["2", "3"], "cats": ["4"]] {
        state.albums[state.albums.firstIndex { $0.id == album }!].photos = ids
    }
    let index = await LibraryIndex(state)
    #expect(index.photosOfFolder.mapValues { $0.map(\.id) } == ["trips": ["1", "2", "3"], "2025": ["2", "3"]])
    #expect(index.photoCounts == ["trips": 3, "2025": 2, "rome": 2, "oslo": 2, "cats": 1])
    // After two devices moved them into each other.
    state.albums[state.albums.firstIndex { $0.id == "trips" }!].parent = "2025"
    #expect(await LibraryIndex(state).photosOfFolder["2025"]?.map(\.id) == ["1", "2", "3"])
}

@Test func albumsAreSortedByTheirNewestPhoto() async {
    var state = library()
    state.photos = (1...5).reversed().map { day in
        Photo(
            id: "\(day)", name: "\(day)", width: 4, height: 3, added: Date(timeIntervalSince1970: Double(day) * 86_400),
            isHidden: day == 5)
    }
    for (album, ids) in ["rome": ["1", "4", "gone"], "oslo": ["5", "2"], "cats": ["3"]] {
        state.albums[state.albums.firstIndex { $0.id == album }!].photos = ids
    }
    let index = await LibraryIndex(state)
    #expect(index.albumsByNewest.map(\.id) == ["oslo", "rome", "cats"])
    #expect(index.photoCounts.filter { index.albums[$0.key]?.kind == .album } == ["oslo": 1, "rome": 2, "cats": 1])
}

@Test func aFoldersRowHasThreeParts() {
    #expect([2, 12, 22].map { RowPart(y: $0, height: 24, isFolder: true) } == [.top, .middle, .bottom])
    #expect([2, 11, 12, 22].map { RowPart(y: $0, height: 24, isFolder: false) } == [.top, .top, .bottom, .bottom])
}

@Test func aDropLandsWhereTheRowSays() {
    let state = library()
    #expect(state.spot(for: "cats", on: "rome", .top) == AlbumSpot(parent: "trips", before: "rome"))
    #expect(state.spot(for: "cats", on: "rome", .bottom) == AlbumSpot(parent: "trips", before: "2025"))
    #expect(state.spot(for: "cats", on: "2025", .middle) == AlbumSpot(parent: "2025"))
    #expect(state.spot(for: "cats", on: "2025", .bottom) == AlbumSpot(parent: "trips"))
    #expect(state.spot(for: "cats", on: "2025", .bottom, isOpen: true) == AlbumSpot(parent: "2025", before: "oslo"))
    #expect(state.spot(for: "oslo", on: "trips", .bottom, isOpen: false) == AlbumSpot(before: "cats"))
}

@Test func aDropThatChangesNothingOrMakesACircleIsRefused() {
    let state = library()
    #expect(state.spot(for: "cats", on: "cats", .top) == nil)
    #expect(state.spot(for: "cats", on: "trips", .bottom) == nil)
    #expect(state.spot(for: "cats", on: "empty", .top) == nil)
    #expect(state.spot(for: "trips", on: "trips", .middle) == nil)
    #expect(state.spot(for: "trips", on: "2025", .middle) == nil)
    #expect(state.spot(for: "trips", on: "oslo", .top) == nil)
}

@Test func aMoveGivesOnlyTheMovedAlbumANewOrder() {
    // As the import gives them, and with a time.
    let orders = ["00000000000000-000000", "00000000000000-000001", "00000000000000-000002", "01798000000000-000000"]
    let albums = orders.enumerated().map { Album(id: "\($0.offset)", name: "", order: $0.element) }
    for before in ["0", "1", "2", "3", nil] {
        let new = Album.orders(placing: ["x", "y"], before: before, among: albums)
        #expect(Set(new.keys) == ["x", "y"])
        var sorted = albums + ["x", "y"].map { Album(id: $0, name: "", order: new[$0] ?? "") }
        sorted.sort(by: Album.isInOrder)
        var wanted = albums.map(\.id)
        wanted.insert(contentsOf: ["x", "y"], at: before.flatMap(wanted.firstIndex) ?? 4)
        #expect(sorted.map(\.id) == wanted)
    }
}

@Test func anyNumberOfMovesKeepsTheOrder() {
    var random = Numbers(state: 7)
    // Two devices gave the same order to three of them.
    var albums = ["", "a", "a", "a", "b", "b!"].enumerated().map { Album(id: "\($0.offset)", name: "", order: $0.element) }
    for _ in 0..<2000 {
        var wanted = albums.sorted(by: Album.isInOrder).map(\.id)
        let moved = wanted.remove(at: Int(random.next() % 6)), place = Int(random.next() % 6)
        let new = Album.orders(placing: [moved], before: place < 5 ? wanted[place] : nil, among: albums)
        wanted.insert(moved, at: place)
        for index in albums.indices { albums[index].order = new[albums[index].id] ?? albums[index].order }
        #expect(albums.sorted(by: Album.isInOrder).map(\.id) == wanted)
    }
}

/// The same numbers on every run.
private struct Numbers: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
}
