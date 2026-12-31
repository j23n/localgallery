import Crypto
import Foundation
import GalleryModel
import GallerySealed
import Testing

@testable import GalleryPeople

private let ines = "person:3f0c1c1e-6a0b-4a53-9d0e-0d9a5b3f7c21"
private let joined = "person:b7d2f6a4-1c55-4e0f-8a37-52f1c9e0ab10"

/// A folder that both apps reach, as in a build with a team.
private struct Place {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var namesKey: SealedKey { .file(folder.appendingPathComponent("names.key")) }
    var photosKey: SealedKey { .file(folder.appendingPathComponent("photos.key")) }
    var share: PeopleShare { PeopleShare(folder: folder, namesKey: namesKey, photosKey: photosKey) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// What the People app does, written without this app's code.
    func leaveNames(_ json: String) throws {
        let key = SymmetricKey(size: .bits256), name = "names-1.sealed"
        try key.withUnsafeBytes { Data($0) }.write(to: folder.appendingPathComponent("names.key"))
        let box = try AES.GCM.seal(Data(json.utf8), using: key, authenticating: Data(name.utf8))
        try #require(box.combined).write(to: folder.appendingPathComponent(name))
    }

    func readPhotos() throws -> String { String(decoding: try read("photos-1.sealed"), as: UTF8.self) }

    func read(_ name: String) throws -> Data {
        let key = try SymmetricKey(data: #require(try photosKey.read()))
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: folder.appendingPathComponent(name)))
        return try AES.GCM.open(box, using: key, authenticating: Data(name.utf8))
    }

    /// The portraits that the photos name, and those that are there.
    func portraits() throws -> (named: [String?], there: [String]) {
        let there = try files().filter { $0.hasPrefix("portrait-") }
        return (try #require(share.photos()).map(\.portrait), there.map { String($0.dropFirst(9).dropLast(7)) })
    }

    func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    func end() { try? FileManager.default.removeItem(at: folder) }
}

@Test func theNamesOfThePeopleAppAreRead() throws {
    let place = try Place()
    defer { place.end() }
    #expect(try place.share.names() == nil)
    try place.leaveNames(
        """
        {"version":1,"madeAt":"2026-12-31T11:00:00Z","new":true,"people":[{"id":"\(ines)","joined":["\(joined)"],\
        "name":"Ines Cardoso","contactNames":["Inês Cardoso"],"detail":"Choir"}]}
        """)
    let entry = PeopleEntry(id: ines, joined: [joined], name: "Ines Cardoso", contactNames: ["Inês Cardoso"])
    #expect(try place.share.names() == PeopleNames([entry]))
}

@Test func aFileThatCannotBeReadIsNotGone() throws {
    let place = try Place()
    defer { place.end() }
    try place.leaveNames(#"{"version":2,"madeAt":"2026-12-31T11:00:00Z","people":[]}"#)
    #expect(throws: PeopleShare.Unknown.self) { try place.share.names() }
    try FileManager.default.removeItem(at: place.folder.appendingPathComponent("names.key"))
    #expect(throws: PeopleShare.Unknown.self) { try place.share.names() }
}

@Test func thePeopleAppCanReadThePhotos() async throws {
    let place = try Place()
    defer { place.end() }
    let book = PeopleBook([PeopleEntry(id: ines, joined: [joined], name: "Ines Cardoso")])
    let state = LibraryState(
        photos: [photo("a", "person:1"), photo("b", "person:1", "person:2"), photo("c", "person:3", "person:4")],
        people: [
            // The first two are the same one in People.
            Person(id: "person:1", name: "Ines", peopleID: ines), Person(id: "person:2", name: "I.", peopleID: joined),
            Person(id: "person:3", name: "Ada", isHidden: true, peopleID: ines),
            Person(id: "person:4", name: "Ben", peopleID: "person:elsewhere"),
        ])
    let photos = PhotosOfEntry.all(in: state, book)
    try await place.share.write(photos, at: Date(timeIntervalSince1970: 1_798_715_100.5))
    #expect(
        try place.readPhotos() == """
            {"madeAt":"2026-12-31T11:05:00Z","people":[{"id":"\(ines)",\
            "link":"com.j23n.localgallery.next://person?people=\(ines)","photos":2}],"version":1}
            """)
    #expect(place.share.photos() == photos)

    try place.share.clear()
    #expect(try place.files() == [])
    try place.share.clear()
}

@Test func peopleGetsThePictureThatTheLibraryShows() async throws {
    let place = try Place()
    defer { place.end() }
    try place.leaveNames(
        """
        {"version":1,"madeAt":"2026-12-31T11:00:00Z","portraits":true,"people":[{"id":"\(ines)","joined":[],\
        "name":"Ines Cardoso","contactNames":[]}]}
        """)
    let names = try #require(try place.share.names())
    #expect(names.wantsPortraits)
    let book = PeopleBook(names.entries)
    var state = LibraryState(
        photos: ["new", "guess", "old"].map { shows("person:1", $0, isGuess: $0 == "guess") },
        people: [Person(id: "person:1", name: "Ines", cover: "old", peopleID: ines)])
    var isOffline = false
    func write() async throws -> Bool {
        try await place.share.write(PhotosOfEntry.all(in: state, book), EntryPortraits(state, book), at: Date()) {
            if isOffline { throw LibraryError.notReachable }
            return Data("jpeg of \($0.photo)".utf8)
        }
    }

    // The one that was chosen, under the name that its content gives it.
    #expect(try await write())
    let old = SHA256.hash(data: Data("jpeg of old".utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
    #expect(try place.portraits() == ([String(old)], [String(old)]))
    #expect(try place.read("portrait-\(old).sealed") == Data("jpeg of old".utf8))
    #expect(try place.readPhotos().contains(#""chosen":true"#))

    // It isn't made again, and stays while another one can't be made.
    isOffline = true
    #expect(try await write())
    state.people[0].cover = nil
    #expect(try await !write())
    #expect(try place.portraits() == ([String(old)], [String(old)]))

    // But not when its photo is hidden meanwhile.
    state.photos[2].isHidden = true
    #expect(try await !write())
    #expect(try place.portraits() == ([nil], []))

    // The newest photo where someone said who it is.
    isOffline = false
    #expect(try await write())
    let new = PeopleShare.version(of: Data("jpeg of new".utf8))
    #expect(try place.portraits() == ([new], [new]))
    #expect(try !place.readPhotos().contains("chosen"))
    state.photos[0].trashed = Date()
    #expect(try await write())
    #expect(try place.portraits() == ([nil], []))

    // All of them go when People doesn't want them anymore, or this app doesn't share.
    state.photos[0].trashed = nil
    #expect(try await write())
    try await place.share.write(PhotosOfEntry.all(in: state, book), at: Date())
    #expect(try place.portraits() == ([nil], []))
    #expect(try await write())
    try place.share.clear()
    #expect(try place.files() == ["names-1.sealed", "names.key"])
}

@Test func aChosenPictureGoesBeforeOneWithMorePhotos() {
    let book = PeopleBook([PeopleEntry(id: ines, name: "Ines")])
    var state = LibraryState(
        photos: [shows("person:1", "a"), shows("person:1", "b"), shows("person:2", "c")],
        people: [Person(id: "person:1", name: "Ines", peopleID: ines), Person(id: "person:2", name: "I.", peopleID: ines)])
    #expect(EntryPortraits(state, book).best(for: ines)?.portrait.photo == "a")
    state.people[1].cover = "c"
    #expect(EntryPortraits(state, book).best(for: ines)?.portrait.photo == "c")
    state.people[1].isHidden = true
    #expect(EntryPortraits(state, book).best(for: ines)?.portrait.photo == "a")
    state.people[0].isHidden = true
    #expect(EntryPortraits(state, book).best(for: ines) == nil)
}

private func shows(_ person: String, _ id: String, isGuess: Bool = false) -> Photo {
    var photo = photo(id, person)
    let area = FaceArea(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
    photo.faces = [Face(id: "face", area: area, person: person, isGuess: isGuess)]
    return photo
}

private func photo(_ id: String, _ people: String...) -> Photo {
    Photo(id: id, name: id, width: 3, height: 2, added: .distantPast, people: people)
}
