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

    func readPhotos() throws -> String {
        let name = "photos-1.sealed", key = try SymmetricKey(data: #require(try photosKey.read()))
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: folder.appendingPathComponent(name)))
        return String(decoding: try AES.GCM.open(box, using: key, authenticating: Data(name.utf8)), as: UTF8.self)
    }

    func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    func end() { try? FileManager.default.removeItem(at: folder) }
}

@Test func theNamesOfThePeopleAppAreRead() throws {
    let place = try Place()
    defer { place.end() }
    #expect(try place.share.entries() == nil)
    try place.leaveNames(
        """
        {"version":1,"madeAt":"2026-12-31T11:00:00Z","new":true,"people":[{"id":"\(ines)","joined":["\(joined)"],\
        "name":"Ines Cardoso","contactNames":["Inês Cardoso"],"detail":"Choir"}]}
        """)
    let entry = PeopleEntry(id: ines, joined: [joined], name: "Ines Cardoso", contactNames: ["Inês Cardoso"])
    #expect(try place.share.entries() == [entry])
}

@Test func aFileThatCannotBeReadIsNotGone() throws {
    let place = try Place()
    defer { place.end() }
    try place.leaveNames(#"{"version":2,"madeAt":"2026-12-31T11:00:00Z","people":[]}"#)
    #expect(throws: PeopleShare.Unknown.self) { try place.share.entries() }
    try FileManager.default.removeItem(at: place.folder.appendingPathComponent("names.key"))
    #expect(throws: PeopleShare.Unknown.self) { try place.share.entries() }
}

@Test func thePeopleAppCanReadThePhotos() throws {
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
    try place.share.write(photos, at: Date(timeIntervalSince1970: 1_798_715_100.5))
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

private func photo(_ id: String, _ people: String...) -> Photo {
    Photo(id: id, name: id, width: 3, height: 2, added: .distantPast, people: people)
}
