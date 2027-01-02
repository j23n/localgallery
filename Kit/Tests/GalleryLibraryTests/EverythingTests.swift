import Foundation
import GalleryModel
import Testing
@testable import GalleryLibrary

/// Everything that a person can do on one device shows on the others.
@Suite struct EverythingTests {
    private static let trips = "album:11111111-1111-4111-8111-111111111111", rome = "album:22222222-2222-4222-8222-222222222222"

    /// A new kind of change doesn't compile here. Add it to the list in
    /// ``everyChangeGoesAcross()`` too.
    private static func kind(_ change: LibraryChange) -> String {
        switch change {
        case .setFavorite: "setFavorite"
        case .setHidden: "setHidden"
        case .addTag: "addTag"
        case .removeTag: "removeTag"
        case .setTaken: "setTaken"
        case .setTimes: "setTimes"
        case .setPlace: "setPlace"
        case .setPlaces: "setPlaces"
        case .forgetPlaces: "forgetPlaces"
        case .setCaption: "setCaption"
        case .saveEdit: "saveEdit"
        case .showEdit: "showEdit"
        case .trash: "trash"
        case .chooseSimilar: "chooseSimilar"
        case .restore: "restore"
        case .erase: "erase"
        case .makeAlbum: "makeAlbum"
        case .renameAlbum: "renameAlbum"
        case .moveAlbum: "moveAlbum"
        case .removeFolder: "removeFolder"
        case .deleteAlbum: "deleteAlbum"
        case .addToAlbum: "addToAlbum"
        case .removeFromAlbum: "removeFromAlbum"
        case .setAlbumCover: "setAlbumCover"
        case .addPerson: "addPerson"
        case .removePerson: "removePerson"
        case .addFace: "addFace"
        case .nameFace: "nameFace"
        case .unnameFace: "unnameFace"
        case .removeFace: "removeFace"
        case .nameFaces: "nameFaces"
        case .checkFaces: "checkFaces"
        case .removeFaces: "removeFaces"
        case .renamePerson: "renamePerson"
        case .setPersonHidden: "setPersonHidden"
        case .setPersonFeatured: "setPersonFeatured"
        case .setPersonCover: "setPersonCover"
        case .setPersonContact: "setPersonContact"
        case .setPersonPeopleID: "setPersonPeopleID"
        case .mergePeople: "mergePeople"
        case .setMemoriesHidden: "setMemoriesHidden"
        case .setFindsTags: "setFindsTags"
        case .setFindsFaces: "setFindsFaces"
        case .resetTags: "resetTags"
        case .resetFaces: "resetFaces"
        case .answer: "answer"
        }
    }

    /// All of the state but what's about the device itself.
    private func shared(_ library: SyncedLibrary) async -> LibraryState {
        var state = await library.state()
        for index in state.photos.indices { state.photos[index].onDevice = [] }
        state.sync = SyncStatus()
        state.tagging.look = LookState()
        state.faceFinding.look = LookState()
        return state
    }

    private func sidecar(_ people: String...) -> String {
        """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:digiKam="http://www.digikam.org/ns/1.0/">
        <digiKam:TagsList><rdf:Seq>\(people.map { "<rdf:li>People/\($0)</rdf:li>" }.joined())</rdf:Seq></digiKam:TagsList></rdf:Description></rdf:RDF></x:xmpmeta>
        """
    }

    @Test func everyChangeGoesAcross() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        try world.file("in/a.jpg.xmp", sidecar("Ada", "Ben"))
        let a = try #require(try await mac.add(world.file("in/a.jpg", "photo a")).added.first)
        let b = try #require(try await phone.add(world.file("b.jpg", "photo b")).added.first)
        try await world.settle(mac, phone)
        #expect(await shared(mac) == shared(phone))
        #expect(await mac.state().photos.count == 2)
        let people = await mac.state().people
        let ada = try #require(people.first { $0.name == "Ada" }).id, ben = try #require(people.first { $0.name == "Ben" }).id

        var done: Set<String> = [], isOnMac = false
        /// Makes the change on one device and looks for it on the other, in turns.
        func change(_ change: LibraryChange) async throws {
            isOnMac.toggle()
            let (here, there) = isOnMac ? (mac, phone) : (phone, mac), before = await shared(there)
            world.clock.advance(1)
            try await here.perform(change)
            try await world.settle(here, there)
            let after = await shared(there)
            #expect(after != before, "\(change) doesn’t show")
            #expect(await shared(here) == after, "\(change)")
            done.insert(Self.kind(change))
        }

        try await change(.setFavorite([a, b], true))
        try await change(.setHidden([b], true))
        try await change(.addTag([a, b], "Objects/Dog"))
        try await change(.removeTag([b], "Objects/Dog"))
        try await change(.setTaken(a, CaptureDate(text: "2020-07-01T12:00:00+02:00")))
        try await change(.setTimes([a: CaptureDate(date: Date(timeIntervalSince1970: 1_593_600_000), offset: 0), b: CaptureDate(date: Date(timeIntervalSince1970: 1_593_700_000), offset: 3600)]))
        try await change(.setPlaces([b: Place(latitude: 41.8, longitude: 12.4)]))
        try await change(.forgetPlaces([b]))
        try await change(.setPlace([a], Place(latitude: 41.9, longitude: 12.5)))
        try await change(.setCaption(a, "Rome"))
        try await change(.saveEdit(a, EditSteps(mono: .init()), base: nil))
        try await change(.showEdit(a, nil))
        try await change(.makeAlbum(id: Self.trips, name: "Trips", kind: .folder, parent: nil))
        try await change(.makeAlbum(id: Self.rome, name: "Rome", kind: .album, parent: nil))
        try await change(.renameAlbum(Self.rome, "Roma"))
        try await change(.moveAlbum(Self.rome, to: AlbumSpot(parent: Self.trips)))
        try await change(.addToAlbum(Self.rome, [b, a]))
        try await change(.setAlbumCover(Self.rome, a))
        try await change(.removeFromAlbum(Self.rome, [b]))
        let cleo = Person.newID(), face = Face.newID(), area = FaceArea(x: 0.2, y: 0.2, width: 0.3, height: 0.4)
        try await change(.addPerson([a, b], .new(id: cleo, name: "Cleo")))
        try await change(.removePerson([a], cleo))
        try await change(.addFace(b, id: face, area, .known(ada)))
        try await change(.setPersonCover(ada, b))
        try await change(.nameFace(b, face: face, .known(cleo)))
        try await change(.unnameFace(b, face: face))
        try await change(.removeFace(b, face: face))
        let faces = [FaceRef(photo: a, face: Face.newID()), FaceRef(photo: b, face: Face.newID())]
        for one in faces { try await change(.addFace(one.photo, id: one.face, area, .known(ada))) }
        try await change(.nameFaces(faces, .known(cleo)))
        try await change(.checkFaces(cleo, are: [faces[0]], areNot: [faces[1]]))
        try await change(.removeFaces(faces))
        try await change(.setPersonHidden(ben, true))
        try await change(.setPersonFeatured(ada, true))
        try await change(.setPersonContact(ada, ContactLink(id: "1", name: "Ada Lindqvist")))
        try await change(.setPersonPeopleID(ada, "person:in-people"))
        try await change(.renamePerson(ben, "Ada"))
        // Two people with one name are a question on both.
        let review = try #require(await phone.state().reviews.first)
        try await change(.answer(reviewID: review.id, .keepPeopleApart))
        try await change(.mergePeople(into: ada, from: ben))
        try await change(.setMemoriesHidden(["on/12-23"], true))
        try await change(.setFindsTags(false))
        try await change(.setFindsFaces(true))
        try await change(.resetTags(.everything))
        try await change(.resetFaces(.everything))
        try await change(.trash([b]))
        try await change(.restore([b]))
        try await change(.chooseSimilar(keep: [a], trash: [b]))
        try await change(.restore([b]))
        let cities = Album.newID()
        try await change(.makeAlbum(id: cities, name: "Cities", kind: .folder, parent: Self.trips))
        try await change(.moveAlbum(Self.rome, to: AlbumSpot(parent: cities)))
        try await change(.removeFolder(cities))
        #expect(await phone.state().albumTree().map { $0.children.map(\.id) } == [[Self.rome]])
        try await change(.deleteAlbum(Self.trips))

        // A new device has all of it, and what's erased is gone there too.
        let pad = try await world.join("iPad", .pad, to: mac)
        try await world.settle(mac, phone, pad)
        #expect(await shared(pad) == shared(mac))
        #expect(try await pad.text(a, await pad.state().photos.first { $0.id == a }?.edits.first?.id) == #"photo a {"mono":{"strength":1}} 400"#)
        try await change(.erase([b]))
        try await world.settle(mac, phone, pad)
        #expect(await pad.state().photos.map(\.id) == [a])
        #expect(await shared(pad) == shared(mac))
        #expect(done.count == 46)
    }
}
