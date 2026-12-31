import Foundation
import GalleryModel
import GallerySealed
import GalleryWidgets
import Testing

private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

private func photo(_ name: String, tags: [String] = [], favorite: Bool = false) -> Photo {
    Photo(
        id: "photo:\(name)", name: "\(name).jpg", width: 400, height: 300, added: now, isFavorite: favorite, tags: tags)
}

private func plan(_ state: LibraryState, _ wanted: Set<String>, day: Date = now) -> WidgetPlan {
    WidgetPlan(state, wanted: wanted, day: day)
}

private func ids(_ plan: WidgetPlan, _ choice: String) -> Set<String> { Set((plan.photos[choice] ?? []).map(\.id)) }

/// A store in a folder of its own, which goes away with it.
private final class Place {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let key = SealedKey.new()
    var store: WidgetStore { WidgetStore(folder: folder, key: key) }
    var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }

    /// Writes with pictures that hold the photo's ID and version. Returns whether something was new.
    @discardableResult
    func write(_ plan: WidgetPlan) async throws -> Bool {
        try await store.write(plan) { Data("\($0.id) \($0.shownEdit ?? "original")".utf8) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

// MARK: The plan

@Test func onlyPhotosOfWantedChoicesLeaveTheLibrary() {
    let state = LibraryState(photos: [photo("a", favorite: true), photo("b")])
    #expect(plan(state, []).photos.isEmpty)
    #expect(plan(state, ["favorites"]).photos.keys.sorted() == ["favorites"])
    #expect(ids(plan(state, ["favorites"]), "favorites") == ["photo:a"])
    #expect(ids(plan(state, ["all"]), "all") == ["photo:a", "photo:b"])
}

@Test func hiddenDeletedAndMissingPhotosStayOut() {
    var hidden = photo("hidden"), trashed = photo("trashed"), video = photo("video"), missing = photo("missing")
    hidden.isHidden = true
    trashed.trashed = now
    video.kind = .video
    missing.onDevice = []
    let state = LibraryState(photos: [hidden, trashed, video, missing, photo("shown")])
    #expect(ids(plan(state, ["all"]), "all") == ["photo:shown"])
}

@Test func photosOfSomeoneHiddenStayOut() {
    var both = photo("both")
    both.people = ["person:anna", "person:ben"]
    var anna = photo("anna")
    anna.people = ["person:anna"]
    let state = LibraryState(
        photos: [both, anna],
        people: [Person(id: "person:anna", name: "Anna"), Person(id: "person:ben", name: "Ben", isHidden: true)])
    #expect(ids(plan(state, ["all"]), "all") == ["photo:anna"])
    #expect(ids(plan(state, ["person:anna"]), "person:anna") == ["photo:anna"])
}

@Test func choicesHaveAlbumsPeopleAndTagsWithTheirPaths() {
    var hidden = photo("hidden", tags: ["Secret"])
    hidden.isHidden = true
    let state = LibraryState(
        photos: [photo("a", tags: ["Nature/Lake"]), hidden],
        albums: [
            Album(id: "album:trips", name: "Trips", kind: .folder),
            Album(id: "album:lake", name: "Lake", parent: "album:trips"),
        ],
        people: [
            Person(id: "person:anna", name: "Anna"), Person(id: "person:unnamed", name: ""),
            Person(id: "person:hidden", name: "Ben", isHidden: true),
        ])
    let choices = plan(state, []).choices
    #expect(choices.map(\.id) == ["all", "favorites", "album:lake", "person:anna", "tag:Nature", "tag:Nature/Lake"])
    #expect(choices.map(\.path) == [nil, nil, "Trips", nil, nil, "Nature"])
    #expect(choices.map(\.kind) == [.all, .favorites, .album, .person, .tag, .tag])
}

@Test func aTagShowsThoseBelowItToo() {
    let state = LibraryState(photos: [photo("a", tags: ["Nature/Lake"]), photo("b", tags: ["Natures"])])
    #expect(ids(plan(state, ["tag:Nature"]), "tag:Nature") == ["photo:a"])
}

@Test func foldersInEachOtherEnd() {
    let state = LibraryState(albums: [
        Album(id: "album:a", name: "A", kind: .folder, parent: "album:b"),
        Album(id: "album:b", name: "B", kind: .folder, parent: "album:a"),
    ])
    #expect(plan(state, []).choices.count == 2)
}

@Test func aNewPhotoLeavesTheOthersInPlace() {
    let photos = (0..<200).map { photo("\($0)") }
    let before = plan(LibraryState(photos: photos), ["all"])
    let after = plan(LibraryState(photos: photos + [photo("new")]), ["all"])
    #expect(before.photos["all"]?.count == WidgetPlan.photosPerChoice)
    #expect(ids(before, "all").subtracting(ids(after, "all")).count <= 1)
    let tomorrow = plan(LibraryState(photos: photos), ["all"], day: now.addingTimeInterval(86_400))
    #expect(ids(before, "all") != ids(tomorrow, "all"))
}

// MARK: The hours

@Test func everyHourShowsTheNextPhoto() {
    let photos = ["a", "b", "c"].map { WidgetPhoto(id: $0, picture: $0) }
    let content = WidgetContent(photos: ["all": photos, "one": [photos[0]], "none": []])
    let start = Date(timeIntervalSinceReferenceDate: 3 * 3600 + 600)
    let hours = content.hours(of: "all", from: start, count: 4)
    #expect(hours.map(\.photo.id) == ["a", "b", "c", "a"])
    #expect(hours.map { $0.date.timeIntervalSince(start) } == [0, 3000, 6600, 10_200])
    #expect(content.hours(of: "all", from: start, count: 4, shift: 1).map(\.photo.id) == ["b", "c", "a", "b"])
    #expect(content.hours(of: "one", from: start, count: 4).count == 1)
    #expect(content.hours(of: "none", from: start, count: 4).isEmpty)
    #expect(content.hours(of: "gone", from: start, count: 4).isEmpty)
}

// MARK: The store

@Test func theWidgetReadsWhatTheAppWrote() async throws {
    let place = Place()
    #expect(place.store.content() == nil)
    let plan = plan(LibraryState(photos: [photo("a", favorite: true)]), ["favorites"])
    #expect(try await place.write(plan))
    let content = try #require(place.store.content())
    #expect(content.choices == plan.choices)
    let shown = try #require(content.photos["favorites"]?.first)
    #expect(try place.store.picture(of: shown) == Data("photo:a original".utf8))
    #expect(try await !place.write(plan))
}

@Test func nothingInTheFilesIsReadable() async throws {
    let place = Place()
    let state = LibraryState(photos: [photo("a")], albums: [Album(id: "album:x", name: "Our wedding")])
    try await place.write(plan(state, ["all"]))
    #expect(place.files.count == 2)
    for name in place.files {
        let data = try Data(contentsOf: place.folder.appendingPathComponent(name))
        #expect(!name.contains("photo"))
        #expect(data.range(of: Data("photo:a".utf8)) == nil)
        #expect(data.range(of: Data("wedding".utf8)) == nil)
    }
    #expect(WidgetStore(folder: place.folder, key: SealedKey.new()).content() == nil)
}

@Test func picturesThatNoWidgetNeedsAreDeleted() async throws {
    let place = Place()
    let state = LibraryState(photos: [photo("a", favorite: true), photo("b")])
    try await place.write(plan(state, ["all"]))
    #expect(place.files.count == 3)
    try await place.write(plan(state, ["favorites"]))
    #expect(place.files.count == 2)
    try await place.write(plan(state, []))
    #expect(place.files == ["content"])
    try SealedFolder.clear(place.folder)
    #expect(place.files.isEmpty)
}

@Test func anEditReplacesThePicture() async throws {
    let place = Place()
    var a = photo("a")
    try await place.write(plan(LibraryState(photos: [a]), ["all"]))
    let before = place.files
    a.shownEdit = "edit"
    #expect(try await place.write(plan(LibraryState(photos: [a]), ["all"])))
    #expect(place.files.count == 2)
    #expect(place.files != before)
    let shown = try #require(place.store.content()?.photos["all"]?.first)
    #expect(try place.store.picture(of: shown) == Data("photo:a edit".utf8))
}

@Test func aLargerPictureReplacesTheThumbnail() async throws {
    let place = Place()
    var a = photo("a")
    a.onDevice = .thumb
    #expect(a.widgetSize == .thumb)
    try await place.write(plan(LibraryState(photos: [a]), ["all"]))
    let before = place.files
    a.onDevice = .all
    #expect(a.widgetSize == .preview)
    #expect(try await place.write(plan(LibraryState(photos: [a]), ["all"])))
    #expect(place.files != before)
}

@Test func aPictureThatFailsIsLeftOut() async throws {
    let place = Place()
    let state = LibraryState(photos: [photo("a"), photo("b")])
    _ = try await place.store.write(plan(state, ["all"])) { photo in
        if photo.id == "photo:a" { throw LibraryError.notReachable }
        return Data([1])
    }
    #expect(place.store.content()?.photos["all"]?.map(\.id) == ["photo:b"])
}

@Test func aSwappedFileIsRefused() async throws {
    let place = Place()
    try await place.write(plan(LibraryState(photos: [photo("a"), photo("b")]), ["all"]))
    let photos = try #require(place.store.content()?.photos["all"])
    let first = place.folder.appendingPathComponent(photos[0].picture)
    try Data(contentsOf: place.folder.appendingPathComponent(photos[1].picture)).write(to: first)
    #expect(throws: (any Error).self) { try place.store.picture(of: photos[0]) }
}

@Test func theKeyInAFileStays() throws {
    let place = Place()
    let key = SealedKey.file(place.folder.appendingPathComponent("Keys/key"))
    #expect(try key.read() == nil)
    let made = try key.readOrMake()
    #expect(made.count == 32)
    #expect(try key.readOrMake() == made)
}

// MARK: Memories

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func memory(_ id: String) -> WidgetMemory {
    WidgetMemory(id: id, title: id, dates: "", photo: WidgetPhoto(id: "photo:\(id)", picture: id))
}

@Test func theBestMemoryComesInTheMorning() {
    let content = WidgetContent(memories: [
        "2026-12-23": ["a", "b", "c", "d"].map(memory), "2026-12-24": [memory("e")],
    ])
    let shown = content.memories(from: time(23, 7, 30), count: 5, calendar: berlin)
    #expect(shown.map(\.memory.id) == ["a", "b", "c", "e", "e"])
    #expect(shown.map(\.date) == [time(23, 7, 30), time(23, 12), time(23, 18), time(24, 0), time(24, 6)])
    #expect(content.memories(from: time(23, 2), count: 1, calendar: berlin).map(\.memory.id) == ["d"])
}

@Test func memoriesEndWithTheLastDay() {
    let content = WidgetContent(memories: ["2026-12-23": [memory("a")]])
    #expect(content.memories(from: time(23, 13), count: 8, calendar: berlin).count == 2)
    #expect(content.memories(from: time(24, 13), count: 8, calendar: berlin).isEmpty)
    #expect(WidgetContent().memories(from: time(23, 13), count: 8, calendar: berlin).isEmpty)
}

@Test func aMemoryNeedsAPictureOnThisDevice() {
    var video = photo("video"), missing = photo("missing")
    video.kind = .video
    missing.onDevice = []
    let memory = WidgetPlan.Memory(id: "m", title: "", dates: "", photos: [video, missing, photo("a"), photo("b")])
    #expect(memory?.photo.id == "photo:a")
    #expect(WidgetPlan.Memory(id: "m", title: "", dates: "", photos: [video, missing]) == nil)
}

@Test func memoriesAreWrittenAndDeleted() async throws {
    let place = Place()
    let state = LibraryState(photos: [photo("a")])
    let memory = try #require(WidgetPlan.Memory(id: "m", title: "Lake", dates: "2024", photos: state.photos))
    let day = WidgetMemory.day(now)
    #expect(try await place.write(WidgetPlan(state, wanted: [], memories: [day: [memory]], day: now)))
    let shown = try #require(place.store.content()?.memories?[day]?.first)
    #expect(shown.title == "Lake")
    #expect(try place.store.picture(of: shown.photo) == Data("photo:a original".utf8))
    #expect(try await place.write(plan(state, [])))
    #expect(place.store.content()?.memories == nil)
    #expect(place.files == ["content"])
}

// MARK: Links and pictures

@Test func aLinkComesBackFromItsURL() throws {
    for link in [WidgetLink.photos(of: "all"), .photos(of: "tag:Food & Drink/Café", photo: "photo:a"), .memory("on/12-23"), .inPeople("person:a")] {
        #expect(WidgetLink(try #require(link.url)) == link)
    }
    #expect(WidgetLink(try #require(URL(string: "https://photos?of=all"))) == nil)
    #expect(WidgetLink(try #require(URL(string: "com.j23n.localgallery.next://photos"))) == nil)
}

@Test(arguments: [(3000, 2000), (2000, 3000), (300, 200), (1, 5000)], [(510.0, 510.0), (1092.0, 510.0), (1092.0, 1146.0)])
func aCropFillsTheWidget(_ picture: (Int, Int), _ widget: (Double, Double)) {
    let crop = WidgetCrop(picture: picture, widget: widget)
    let scale = Double(crop.longestSide) / Double(max(picture.0, picture.1))
    #expect(scale <= 1)
    #expect(crop.width >= 1 && crop.height >= 1)
    #expect(crop.x >= 0 && crop.y >= 0)
    #expect(crop.x + crop.width <= Int((Double(picture.0) * scale).rounded()))
    #expect(crop.y + crop.height <= Int((Double(picture.1) * scale).rounded()))
    #expect(Double(crop.width * crop.height) <= WidgetCrop.mostPixels)
}
