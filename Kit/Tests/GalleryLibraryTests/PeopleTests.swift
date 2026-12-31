import Automerge
import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

@Suite struct PeopleTests {
    private let left = FaceArea(x: 0.1, y: 0.2, width: 0.2, height: 0.3), right = FaceArea(x: 0.6, y: 0.2, width: 0.2, height: 0.3)

    private func one() async throws -> (World, SyncedLibrary, String) {
        let world = try World(), mac = try await world.first()
        return try (world, mac, #require(await mac.add(world.file("a.jpg", "photo a")).added.first))
    }

    private func two() async throws -> (World, SyncedLibrary, SyncedLibrary, String) {
        let (world, mac, id) = try await one()
        try await mac.sync()
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        return (world, mac, phone, id)
    }

    private func photo(_ library: SyncedLibrary) async throws -> Photo { try #require(await library.state().photos.first) }
    private func names(_ library: SyncedLibrary) async throws -> [String] {
        let state = await library.state(), names = Dictionary(uniqueKeysWithValues: state.people.map { ($0.id, $0.name) })
        return try await photo(library).people.compactMap { names[$0] }.sorted()
    }

    /// Writes what the app itself would, without counting as the person's change.
    private func write(_ library: SyncedLibrary, _ photo: String, _ change: @escaping @Sendable (Document) throws -> Void) async throws {
        let id = try #require(DocumentID(photo))
        try await library.engine.edit(id) { try change($0) }
        try await library.refresh([id])
    }

    @Test func aPersonWithoutAFace() async throws {
        let (world, mac, id) = try await one(), ada = Person.newID()
        let other = try #require(try await mac.add(world.file("b.jpg", "photo b")).added.first)
        try await mac.perform(.addPerson([id], .new(id: ada, name: " Ada ")))
        #expect(await mac.state().people.map(\.name) == ["Ada"])
        try await mac.perform(.addPerson([id, other], .known(ada)))
        #expect(await mac.state().photos.map(\.people) == [[ada], [ada]])
        try await mac.perform(.removePerson([id], ada))
        #expect(await mac.state().photos.first { $0.id == id }?.people == [])
        await #expect(throws: LibraryError.self) { try await mac.perform(.addPerson([id], .new(id: Person.newID(), name: " "))) }
        await #expect(throws: LibraryError.notFound) { try await mac.perform(.addPerson([id], .known("person:nobody"))) }
        #expect(await mac.state().people.count == 1)
    }

    @Test func aFaceGetsANameAndLosesIt() async throws {
        let (_, mac, id) = try await one(), ada = Person.newID(), lena = Person.newID()
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada")))
        try await mac.perform(.addFace(id, id: "f1", left, .known(ada)))
        #expect(try await photo(mac).faces == [Face(id: "f1", area: left, person: ada)])
        // The face took the place of the entry without one, so another name leaves nobody behind.
        try await mac.perform(.nameFace(id, face: "f1", .new(id: lena, name: "Lena")))
        #expect(try await names(mac) == ["Lena"])
        try await mac.perform(.unnameFace(id, face: "f1"))
        #expect(try await photo(mac).faces == [Face(id: "f1", area: left)])
        #expect(try await names(mac) == [])
        // Saying no can be taken back.
        try await mac.perform(.nameFace(id, face: "f1", .known(lena)))
        #expect(try await names(mac) == ["Lena"])
        try await mac.perform(.removePerson([id], lena))
        #expect(try await photo(mac).faces.map(\.person) == [nil])
        try await mac.perform(.removeFace(id, face: "f1"))
        #expect(try await photo(mac).faces.isEmpty)
        await #expect(throws: LibraryError.notFound) { try await mac.perform(.nameFace(id, face: "f1", .known(ada))) }
    }

    @Test func aFaceKeepsItsPersonThroughAMerge() async throws {
        let (_, mac, id) = try await one(), ada = Person.newID(), addie = Person.newID()
        try await mac.perform(.addFace(id, id: "f1", left, .new(id: ada, name: "Ada")))
        try await mac.perform(.addPerson([id], .new(id: addie, name: "Addie")))
        try await mac.perform(.mergePeople(into: addie, from: ada))
        #expect(try await photo(mac).faces.map(\.person) == [addie])
        #expect(try await names(mac) == ["Addie"])
        try await mac.perform(.removePerson([id], addie))
        #expect(try await names(mac) == [])
    }

    @Test func somebodyElseWasOnThePhotos() async throws {
        let (world, mac, a) = try await one(), ada = Person.newID(), lena = Person.newID()
        let b = try #require(try await mac.add(world.file("b.jpg", "photo b")).added.first)
        let c = try #require(try await mac.add(world.file("c.jpg", "photo c")).added.first)
        try await mac.perform(.addFace(a, id: "f1", left, .new(id: ada, name: "Ada")))
        try await mac.perform(.addPerson([b], .known(ada)))
        // One with a face, one without, and one that she isn't on.
        try await mac.perform(.removePerson([a, b, c], ada, instead: .new(id: lena, name: "Lena")))
        func people() async -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: await mac.state().photos.map { ($0.id, $0.people) })
        }
        #expect(await people() == [a: [lena], b: [lena], c: []])
        #expect(await mac.state().photos.first { $0.id == a }?.faces == [Face(id: "f1", area: left, person: lena)])
        // The same person changes nothing.
        try await mac.perform(.removePerson([a], lena, instead: .known(lena)))
        #expect(await people()[a] == [lena])
        try await mac.perform(.removePerson([a, b, c], lena))
        #expect(await people() == [a: [], b: [], c: []])
    }

    @Test func aCoverIsAPhotoOfThePerson() async throws {
        let (_, mac, id) = try await one(), ada = Person.newID()
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada")))
        try await mac.perform(.setPersonCover(ada, id))
        #expect(await mac.state().people.first?.cover == id)
        try await mac.perform(.trash([id]))
        #expect(await mac.state().people.first?.cover == nil)
        try await mac.perform(.restore([id]))
        #expect(await mac.state().people.first?.cover == id)
        try await mac.perform(.removePerson([id], ada))
        #expect(await mac.state().people.first?.cover == nil)
    }

    @Test func aPersonIsLinkedToAContact() async throws {
        let (world, mac, phone, id) = try await two(), ada = Person.newID(), addie = Person.newID()
        let link = ContactLink(id: "ABC:ABPerson", name: "Ada \"Addie\" Lindqvist")
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada", contact: link)))
        try await world.settle(mac, phone)
        #expect(await phone.state().people.first?.contact == link)
        // The link outlives a new name, and goes along when she becomes part of someone without one.
        try await phone.perform(.renamePerson(ada, "Ada L."))
        try await phone.perform(.addPerson([id], .new(id: addie, name: "Addie")))
        try await phone.perform(.mergePeople(into: addie, from: ada))
        try await world.settle(phone, mac)
        #expect(await mac.state().people == [Person(id: addie, name: "Addie", contact: link)])
        try await mac.perform(.setPersonContact(addie, nil))
        #expect(await mac.state().people.first?.contact == nil)
        await #expect(throws: LibraryError.notFound) { try await mac.perform(.setPersonContact("person:nobody", link)) }
    }

    @Test func aMergeKeepsTheContactThatIsThere() async throws {
        let (_, mac, id) = try await one(), ada = Person.newID(), lena = Person.newID()
        let first = ContactLink(id: "1", name: "Ada Lindqvist"), second = ContactLink(id: "2", name: "Lena Berg")
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada", contact: first)))
        try await mac.perform(.addPerson([id], .new(id: lena, name: "Lena")))
        try await mac.perform(.setPersonContact(lena, second))
        try await mac.perform(.mergePeople(into: lena, from: ada))
        #expect(await mac.state().people.map(\.contact) == [second])
    }

    @Test func aPersonIsLinkedToThePeopleApp() async throws {
        let (world, mac, phone, id) = try await two(), ada = Person.newID(), addie = Person.newID(), lena = Person.newID()
        let first = "person:in-people-1", second = "person:in-people-2", contact = ContactLink(id: "1", name: "Lena Berg")
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada", peopleID: first)))
        try await mac.perform(.addPerson([id], .new(id: addie, name: "Addie")))
        try await mac.perform(.addPerson([id], .new(id: lena, name: "Lena", contact: contact, peopleID: second)))
        try await world.settle(mac, phone)
        #expect(await phone.state().people.first { $0.id == ada }?.peopleID == first)
        // It goes along to someone without one, and doesn't take the place of another one.
        try await phone.perform(.mergePeople(into: addie, from: ada))
        try await world.settle(phone, mac)
        #expect(await mac.state().people.first { $0.id == addie }?.peopleID == first)
        try await mac.perform(.mergePeople(into: addie, from: lena))
        #expect(await mac.state().people == [Person(id: addie, name: "Addie", contact: contact, peopleID: first)])
        try await mac.perform(.setPersonPeopleID(addie, nil))
        #expect(await mac.state().people.first?.peopleID == nil)
        await #expect(throws: LibraryError.notFound) { try await mac.perform(.setPersonPeopleID("person:nobody", first)) }
    }

    @Test func twoDevicesMarkOneFace() async throws {
        let (world, mac, phone, id) = try await two(), ada = Person.newID()
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada")))
        try await world.settle(mac, phone)
        var near = left
        near.x += 0.02
        try await mac.perform(.addFace(id, id: "f2", left, .known(ada)))
        try await phone.perform(.addFace(id, id: "f1", near, .known(ada)))
        try await world.settle(mac, phone)
        let there = try await photo(phone).faces
        #expect(try await photo(mac).faces == there)
        #expect(try await photo(mac).faces.map(\.id) == ["f1"])
        // A change goes to both marks.
        try await mac.perform(.nameFace(id, face: "f1", .new(id: Person.newID(), name: "Lena")))
        try await world.settle(mac, phone)
        #expect(try await names(phone) == ["Lena"])
        try await phone.perform(.removeFace(id, face: "f1"))
        try await world.settle(phone, mac)
        #expect(try await photo(mac).faces.isEmpty)
        #expect(try await names(mac) == [])
    }

    @Test func facesFromTwoDevicesStaySideBySide() async throws {
        let (world, mac, phone, id) = try await two()
        try await mac.perform(.addFace(id, id: "f1", right, .new(id: Person.newID(), name: "Ada")))
        try await phone.perform(.addFace(id, id: "f2", left, .new(id: Person.newID(), name: "Lena")))
        try await world.settle(mac, phone)
        #expect(try await photo(mac).faces.map(\.id) == ["f2", "f1"])
        #expect(try await names(phone) == ["Ada", "Lena"])
    }

    /// One device names a face while another removes it. The person stays on the photo.
    @Test func aNameOutlivesItsFace() async throws {
        let (world, mac, phone, id) = try await two(), ada = Person.newID(), lena = Person.newID()
        try await mac.perform(.addFace(id, id: "f1", left, .new(id: ada, name: "Ada")))
        try await world.settle(mac, phone)
        try await mac.perform(.removeFace(id, face: "f1"))
        try await phone.perform(.nameFace(id, face: "f1", .new(id: lena, name: "Lena")))
        try await world.settle(mac, phone)
        #expect(try await photo(mac).faces.isEmpty)
        #expect(try await names(mac) == ["Lena"])
        try await mac.perform(.removePerson([id], lena))
        #expect(try await names(mac) == [])
    }

    // MARK: What the app finds

    @Test func thePersonWinsOverTheApp() async throws {
        let (world, mac, phone, id) = try await two(), ada = Person.newID(), lena = Person.newID()
        for (person, name) in [(ada, "Ada"), (lena, "Lena")] {
            try await mac.perform(.addPerson([id], .new(id: person, name: name)))
            try await mac.perform(.removePerson([id], person))
        }
        // Several faces, because Automerge picks one of two values by chance.
        let faces = ["f0", "f1", "f2", "f3"]
        try await write(mac, id) { document in
            for (index, face) in faces.enumerated() {
                let area = FaceArea(x: Double(index) / 4, y: 0.2, width: 0.2, height: 0.3)
                try document.put(face, in: "faces", StoredFace(area, by: Mark.auto).text())
            }
        }
        try await world.settle(mac, phone)

        // Both name them before they meet.
        try await write(mac, id) { document in for face in faces { try document.put(face, in: "people", StoredPerson(person: ada, by: Mark.auto).text()) } }
        #expect(try await photo(mac).faces.allSatisfy { $0.person == ada && $0.isGuess })
        for face in faces { try await phone.perform(.nameFace(id, face: face, .known(lena))) }
        try await world.settle(mac, phone)
        for library in [mac, phone] { #expect(try await photo(library).faces.allSatisfy { $0.person == lena && !$0.isGuess }) }

        // "Not Lena", and then the app says Lena again.
        func guess(_ person: String) async throws -> String? {
            try await write(phone, id) { try $0.put("f0", in: "people", StoredPerson(person: person, by: Mark.auto).text()) }
            return try await photo(phone).faces.first?.person
        }
        try await phone.perform(.unnameFace(id, face: "f0"))
        #expect(try await guess(lena) == nil)
        // It can still say that it's someone else.
        #expect(try await guess(ada) == ada)
    }

    @Test func manyFacesAreCheckedAtOnce() async throws {
        let (_, mac, id) = try await one(), ada = Person.newID(), left = left, right = right
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada")))
        try await mac.perform(.removePerson([id], ada))
        try await write(mac, id) { document in
            for (face, area) in [("f1", left), ("f2", right)] {
                try document.put(face, in: "faces", StoredFace(area, by: Mark.auto).text())
                try document.put(face, in: "people", StoredPerson(person: ada, by: Mark.auto).text())
            }
        }
        #expect(try await photo(mac).faces.map(\.isGuess) == [true, true])
        try await mac.perform(.checkFaces(ada, are: [FaceRef(photo: id, face: "f1")], areNot: [FaceRef(photo: id, face: "f2")]))
        #expect(try await photo(mac).faces.map(\.person) == [ada, nil])
        #expect(try await photo(mac).faces.map(\.isGuess) == [false, false])
        // The no stays.
        try await write(mac, id) { try $0.put("f2", in: "people", StoredPerson(person: ada, by: Mark.auto).text()) }
        #expect(try await photo(mac).faces.map(\.person) == [ada, nil])
    }

    @Test func aFaceThatIsNoneStaysAway() async throws {
        let (_, mac, id) = try await one(), place = left
        try await write(mac, id) { try $0.put("f1", in: "faces", StoredFace(place, by: Mark.auto).text()) }
        #expect(try await photo(mac).faces.count == 1)
        try await mac.perform(.removeFace(id, face: "f1"))
        try await write(mac, id) { try $0.put("f2", in: "faces", StoredFace(place, by: Mark.auto).text()) }
        #expect(try await photo(mac).faces.isEmpty)
        // The person can mark it after all.
        try await mac.perform(.addFace(id, id: "f3", left, .new(id: Person.newID(), name: "Ada")))
        #expect(try await photo(mac).faces.map(\.id) == ["f3"])
    }

    @Test func damagedEntriesCountForNothing() async throws {
        let (_, mac, id) = try await one()
        try await write(mac, id) { document in
            try document.put("f1", in: "faces", "{\"area\":[0,0,0,0],\"by\":\"me\"}")
            try document.put("f2", in: "faces", "nonsense")
            try document.put("f3", in: "people", "nonsense")
            try document.put("a b c", in: "people", StoredPerson(person: "person:gone", by: Mark.me).text())
        }
        #expect(try await photo(mac).faces.isEmpty)
        #expect(try await photo(mac).people.isEmpty)
    }
}
