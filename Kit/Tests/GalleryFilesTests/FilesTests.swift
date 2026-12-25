import Foundation
import GalleryModel
import GallerySealed
import Testing

@testable import GalleryFiles

private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

/// - Parameter age: in days.
private func photo(_ id: String, name: String? = nil, age: Double = 0, favorite: Bool = false, bytes: Int64 = 10) -> Photo {
    Photo(
        id: "photo:\(id)", name: name ?? "\(id).jpg", width: 400, height: 300, originalBytes: bytes,
        added: now.addingTimeInterval(-age * 86400), isFavorite: favorite)
}

private func ids(_ plan: FilesPlan, _ folder: FilesFolder) -> [String] {
    (plan.photos[folder] ?? []).map { String($0.id.dropFirst(6)) }
}

/// A store in a folder of its own, which goes away with it.
private final class Place {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let key = SealedKey.new()
    var store: FilesStore { FilesStore(folder: root.appendingPathComponent("Content"), key: key) }
    var files: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Content").path)) ?? [])
    }
    /// The photos whose files were made.
    var made: [String] = []
    var changes = 0
    var fails: Set<String> = []

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    /// Writes files that hold the photo's ID and version.
    func write(_ photos: [Photo], people: [Person] = []) async throws {
        try await store.write(FilesPlan(LibraryState(photos: photos, people: people))) { photo in
            if fails.contains(photo.id) { throw LibraryError.notReachable }
            made.append(photo.id)
            let folder = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(photo.name)
            try Data(Self.text(photo).utf8).write(to: file)
            return FilesStore.Copy(file: file, picture: Data("small \(Self.text(photo))".utf8))
        } release: { copy in
            try? FileManager.default.removeItem(at: copy.file.deletingLastPathComponent())
        } changed: {
            changes += 1
        }
    }

    static func text(_ photo: Photo) -> String { "\(photo.id) \(photo.shownEdit ?? "original")" }

    func text(of id: String) throws -> String {
        let item = try #require(store.content()?.item(id))
        let file = root.appendingPathComponent(UUID().uuidString)
        try store.copy(item, to: file)
        return String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }

    func names(_ folder: FilesFolder) -> Set<String> {
        Set(store.content()?.items.filter { $0.folder == folder }.map(\.name) ?? [])
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

// MARK: The plan

@Test func theNewestPhotosAndFavoritesAreInTheFilesApp() {
    let photos = (0..<150).map { photo("\($0)", age: Double($0), favorite: $0 % 50 == 1) }
    let plan = FilesPlan(LibraryState(photos: photos.reversed()))
    #expect(ids(plan, .recents) == (0..<100).map(String.init))
    #expect(ids(plan, .favorites) == ["1", "51", "101"])
}

@Test func hiddenDeletedAndMissingPhotosStayOut() {
    var hidden = photo("hidden"), trashed = photo("trashed"), missing = photo("missing"), ben = photo("ben")
    hidden.isHidden = true
    trashed.trashed = now
    missing.onDevice = [.thumb, .preview]
    ben.people = ["person:ben"]
    var video = photo("video", age: 1)
    video.kind = .video
    let state = LibraryState(
        photos: [hidden, trashed, missing, ben, photo("long", bytes: FilesPlan.largestFile + 1), photo("shown"), video],
        people: [Person(id: "person:ben", name: "Ben", isHidden: true)])
    #expect(ids(FilesPlan(state), .recents) == ["shown", "video"])
}

@Test func theCopiesStayWithinTheRoom() {
    let photos = [
        photo("a", favorite: true, bytes: 40), photo("b", age: 1, bytes: 40), photo("c", age: 2, bytes: 40),
        photo("d", age: 3, favorite: true, bytes: 10),
    ]
    let state = LibraryState(photos: photos)
    #expect(ids(FilesPlan(state, room: 100), .recents) == ["a", "b"])
    // One that's in the other folder takes no room.
    #expect(ids(FilesPlan(state, room: 100), .favorites) == ["a", "d"])
    #expect(ids(FilesPlan(state, room: -5), .recents) == [])
}

// MARK: The store

@Test func theFilesComeBackAndSayNothingWithoutTheKey() async throws {
    let place = try Place()
    try await place.write([photo("a", favorite: true), photo("b", age: 1)])
    #expect(place.made == ["photo:a", "photo:b"])
    #expect(try place.text(of: "recents/photo:a") == "photo:a original")
    #expect(try place.text(of: "favorites/photo:a") == "photo:a original")
    let item = try #require(place.store.content()?.item("recents/photo:b"))
    #expect(try place.store.picture(of: item) == Data("small photo:b original".utf8))
    #expect(place.files.count == 5)
    #expect(!place.files.contains { $0.contains("photo") || $0.contains("jpg") })
    #expect(FilesStore(folder: place.root.appendingPathComponent("Content"), key: SealedKey.new()).content() == nil)
    // Only the sealed ones are left.
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.root.path).filter { $0.count == 36 }.count == 2)
}

@Test func onlyWhatIsNewIsMade() async throws {
    let place = try Place()
    var a = photo("a")
    try await place.write([a, photo("b", age: 1)])
    let anchor = try #require(place.store.content()?.anchor)
    place.made = []
    place.changes = 0
    try await place.write([a, photo("b", age: 1)])
    #expect(place.made.isEmpty && place.changes == 0)
    #expect(place.store.content()?.anchor == anchor)

    a.shownEdit = "edit"
    try await place.write([a, photo("c", age: 2)])
    #expect(place.made == ["photo:a", "photo:c"])
    #expect(try place.text(of: "recents/photo:a") == "photo:a edit")
    let changes = try #require(place.store.content()?.changes(since: anchor))
    #expect(Set(changes.changed.map(\.id)) == ["recents/photo:a", "recents/photo:c"])
    #expect(changes.gone == ["recents/photo:b"])
    #expect(place.files.count == 5)
}

@Test func photosWithOneNameGetTheirOwn() async throws {
    let place = try Place()
    let old = photo("old", name: "IMG_1.HEIC", age: 2), new = photo("new", name: "img_1.heic")
    try await place.write([old])
    let anchor = try #require(place.store.content()?.anchor)
    try await place.write([new, old])
    #expect(place.names(.recents) == ["IMG_1.HEIC", "img_1 2.heic"])
    #expect(place.store.content()?.changes(since: anchor)?.changed.map(\.id) == ["recents/photo:new"])
    try await place.write([new])
    #expect(place.names(.recents) == ["img_1.heic"])
}

@Test func aPhotoThatFailsComesLater() async throws {
    let place = try Place()
    place.fails = ["photo:a"]
    try await place.write([photo("a"), photo("b")])
    #expect(place.names(.recents) == ["b.jpg"])
    place.fails = []
    try await place.write([photo("a"), photo("b")])
    #expect(place.names(.recents) == ["a.jpg", "b.jpg"])
    #expect(place.made == ["photo:b", "photo:a"])
}

@Test func anInterruptedStartGoesOn() async throws {
    let place = try Place()
    let photos = (0..<25).map { photo("\($0)", age: Double($0)) }
    await #expect(throws: CocoaError.self) {
        try await place.store.write(FilesPlan(LibraryState(photos: photos))) { photo in
            if photo.id == "photo:22" { throw CocoaError(.fileWriteOutOfSpace) }
            let file = place.root.appendingPathComponent(photo.name)
            try Data(Place.text(photo).utf8).write(to: file)
            return FilesStore.Copy(file: file, picture: Data([1]))
        } release: { _ in
        } changed: {
        }
    }
    // They're shown ten at a time.
    #expect(place.names(.recents).count == 20)
    try await place.write(photos)
    #expect(place.names(.recents).count == 25)
    #expect(place.made.count == 5)
    #expect(place.files.count == 51)
}

@Test func anEmptyLibraryIsAnEmptyFolder() async throws {
    let place = try Place()
    #expect(place.store.content() == nil)
    try await place.write([])
    #expect(place.store.content()?.items == [])
    #expect(place.store.content()?.bytes == 0)
}

// MARK: Listing

@Test func aFolderIsReadInParts() async throws {
    let place = try Place()
    try await place.write((0..<25).map { photo("\($0)", favorite: $0 < 3) })
    let content = try #require(place.store.content())
    #expect(content.bytes == content.items(in: .recents, after: nil, most: 100).reduce(0) { $0 + $1.bytes })
    var read: [String] = [], last: String?
    while true {
        let part = content.items(in: nil, after: last, most: 10)
        read += part.map(\.id)
        guard part.count == 10 else { break }
        last = part.last?.id
    }
    #expect(read.count == 28 && Set(read).count == 28)
    #expect(content.items(in: .favorites, after: nil, most: 10).count == 3)
}

@Test func anOldOrStrangeAnchorStartsAgain() {
    func item(_ id: Int) -> FilesItem {
        FilesItem(
            id: "recents/\(id)", folder: .recents, name: "\(id)", ownName: "\(id)", bytes: 1, date: now, file: "\(id)",
            picture: "", version: 0)
    }
    var content = FilesContent()
    func put(_ items: [FilesItem]) -> Bool { content.replace(with: items) }
    let start = content.anchor
    #expect(content.changes(since: start)?.changed == [])
    #expect(content.changes(since: "") == nil)
    #expect(content.changes(since: "x") == nil)
    #expect(content.changes(since: FilesContent().anchor) == nil)

    #expect(put([item(0)]))
    #expect(put([]))
    let gone = content.changes(since: start)
    #expect(gone?.gone == ["recents/0"] && gone?.changed == [])
    // It came back.
    #expect(put([item(0)]))
    #expect(content.changes(since: start)?.gone == [])
    #expect(content.changes(since: start)?.changed.count == 1)

    let before = content.anchor
    #expect(put((1...FilesContent.mostGone + 1).map(item)))
    #expect(content.changes(since: before) != nil)
    #expect(put([]))
    #expect(content.changes(since: before) == nil)
    #expect(content.gone.count == FilesContent.mostGone)
}
