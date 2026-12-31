import Foundation
import GalleryModel
import GalleryPeople
import GallerySample
import GalleryWidgets
import Testing

@testable import LocalGallery

@MainActor @Test func aNameFindsThePeopleItMayMean() async throws {
    let library = try await openSample()
    #expect(library.people(matching: "l").map(\.name) == ["Lena"])
    #expect(library.people(matching: " ADA ").map(\.name) == ["Ada"])
    #expect(library.people(matching: "en").isEmpty)
    #expect(library.people(matching: "Lena", without: ["person:lena"]).isEmpty)
    #expect(library.people(matching: "").count == 7)
}

@MainActor @Test func aShortDragMarksAFaceOfTheUsualSize() throws {
    let click = try #require(
        FaceMarking.finished(FaceArea(x: 0.5, y: 0.5, width: 0.001, height: 0), aspect: 1.5))
    #expect(abs(click.midX - 0.5) < 0.001 && abs(click.midY - 0.5) < 0.001)
    // A square on the screen.
    #expect(abs(click.width * 1.5 - click.height) < 0.001)
    let drag = FaceArea(x: 0.9, y: 0.2, width: 0.2, height: 0.3)
    #expect(FaceMarking.finished(drag, aspect: 1.5) == drag.inside)
}

@MainActor @Test func namesComeFromTheAddressBookToo() async throws {
    let library = try await openSample()
    // Lena Berg is in the library already, as Lena.
    #expect(library.people(matching: "berg").map(\.name) == ["Lena"])
    #expect(library.newContacts(matching: "l").map(\.name) == ["Ada Lindqvist", "Lukas Brandt", "Nora Feld"])
    #expect(library.newContacts(matching: "").count == 5)

    let lukas = try #require(library.newContacts(matching: "lukas").first)
    let choice = PersonChoice.new(id: Person.newID(), name: lukas.name, contact: lukas.link)
    #expect(await library.perform(.addPerson(["photo:lake"], choice)))
    for await state in library.library.updates() {
        let person = try #require(state.people.first { $0.name == "Lukas Brandt" })
        #expect(library.contacts.contact(of: person) == lukas)
        break
    }
}

@MainActor @Test func contactsStayAwayWithoutAccess() async {
    for access in [ContactAccess.notAsked, .denied] {
        let contacts = ContactsModel(SampleAddressBook(access: access))
        await contacts.ask()
        #expect(contacts.access == access)
        #expect(contacts.book.contacts.isEmpty)
    }
}

/// Stands in for the People app.
private actor FakePeopleApp: PeopleApp {
    private var shared: PeopleNames?
    private(set) var left: [PhotosOfEntry]?
    private(set) var pictures: [Data] = []
    private var isLocked = false

    init(_ entries: [PeopleEntry], wantsPortraits: Bool = false) {
        shared = PeopleNames(entries, wantsPortraits: wantsPortraits)
    }

    func names() throws -> PeopleNames? {
        if isLocked { throw CocoaError(.fileReadNoPermission) }
        return shared
    }
    func leave(
        _ photos: [PhotosOfEntry], _ portraits: EntryPortraits?,
        cut: @escaping @Sendable (EntryPortrait) async throws -> Data
    ) async throws -> Bool {
        pictures = []
        for photo in photos {
            if let best = portraits?.best(for: photo.id) { pictures.append(try await cut(best.portrait)) }
        }
        left = photos
        return true
    }
    func clear() { left = nil }
    func stopSharing() { shared = nil }
    func lock(_ isLocked: Bool) { self.isLocked = isLocked }
}

@MainActor struct InPeopleTests {
    private let suite = UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }
    private let lena = PeopleEntry(id: "person:in-people-lena", joined: ["person:in-people-old"], name: "Lena Berg")
    private let mira = PeopleEntry(id: "person:in-people-mira", name: "Mira Costa")

    private func open(_ app: FakePeopleApp) async throws -> LibraryModel {
        let library = LibraryModel(
            SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook(),
            inPeople: PeopleModel(app, defaults: defaults))
        await library.prepare()
        library.inPeople.follow(library.library)
        return library
    }

    @Test func peopleGetsNumbersOnlyWhileItIsOn() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = FakePeopleApp([lena, mira]), library = try await open(app)
        #expect(library.inPeople.isPossible && !library.inPeople.isOn)
        #expect(library.newInPeople(matching: "").isEmpty)
        await library.inPeople.turnOn()
        while await app.left == nil { try await Task.sleep(for: .milliseconds(5)) }
        let count = try #require(library.index.photosOfPerson["person:lena"]?.count)
        #expect(await app.left?.map(\.id) == [lena.id])
        #expect(await app.left?.first?.photos == count)
        #expect(library.newInPeople(matching: "") == [mira])

        await library.inPeople.turnOff()
        #expect(await app.left == nil)
        #expect(library.inPeople.book.entries.isEmpty)
        #expect(library.index.people["person:lena"]?.peopleID == lena.id)
        library.inPeople.stop()
    }

    @Test func whatIsLeftGoesOnlyWhenPeopleStopsSharing() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = FakePeopleApp([lena]), library = try await open(app)
        await library.inPeople.turnOn()
        while await app.left == nil { try await Task.sleep(for: .milliseconds(5)) }
        await app.lock(true)
        await library.inPeople.finish()
        #expect(await app.left != nil)
        #expect(library.inPeople.failure != nil && library.inPeople.book.entries == [lena])
        await app.lock(false)
        await app.stopSharing()
        await library.inPeople.finish()
        #expect(await app.left == nil)
        #expect(library.inPeople.isShared == false && library.inPeople.failure == nil)
        library.inPeople.stop()
    }

    @Test func peopleGetsPicturesOnlyWhenItWantsThem() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        for wants in [true, false] {
            let app = FakePeopleApp([lena], wantsPortraits: wants), library = try await open(app)
            await library.inPeople.turnOn()
            while await app.left == nil { try await Task.sleep(for: .milliseconds(5)) }
            #expect(library.inPeople.sharesPortraits == wants)
            #expect(await app.pictures.count == (wants ? 1 : 0))
            if let picture = await app.pictures.first {
                let image = try #require(Bitmap.decode(picture, longestSide: 4096)).image
                #expect(image.width == image.height && (1...512).contains(image.width))
            }
            await library.inPeople.turnOff()
            library.inPeople.stop()
        }
    }

    @Test func aLinkFromPeopleOpensThePhotos() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = try await open(FakePeopleApp([lena, mira]))
        await library.inPeople.turnOn()
        #expect(library.screens(for: .inPeople(lena.id)) == [.person("person:lena")])
        #expect(library.screens(for: .inPeople("person:in-people-old")) == [.person("person:lena")])
        #expect(library.screens(for: .inPeople(mira.id)) == [.people])
        #expect(WidgetLink.inPeople(lena.id).section == .collections)
        library.inPeople.stop()
    }
}
