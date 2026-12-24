import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Two devices that change the same thing without knowing of each other.
@Suite struct ConflictTests {
    private func pair() async throws -> (World, SyncedLibrary, SyncedLibrary, String) {
        let world = try World(), mac = try await world.first()
        let id = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        return (world, mac, phone, id)
    }

    private func edits(_ library: SyncedLibrary) async throws -> (Review, [EditID], EditSteps?) {
        let review = try #require(await library.state().reviews.first)
        guard case .edits(_, let options, let combined) = review.question else { throw LibraryError.notFound }
        return (review, options, combined)
    }

    @Test func anEditGoesAcross() async throws {
        let (world, mac, phone, id) = try await pair()
        try await phone.perform(.saveEdit(id, EditSteps(mono: .init()), base: nil))
        try await world.settle(phone, mac)
        let photo = try #require(await mac.state().photos.first), edit = try #require(photo.shown)
        #expect(edit.author.device == "Phone" && edit.author.deviceKind == .phone && edit.steps == EditSteps(mono: .init()))
        #expect(try await mac.text(id, edit.id) == #"photo a {"mono":{"strength":1}} 400"#)
        #expect(await mac.state().reviews.isEmpty)
        try await mac.perform(.showEdit(id, nil))
        try await world.settle(mac, phone)
        #expect(await phone.state().photos.first?.shownEdit == nil)
        #expect(await phone.state().photos.first?.edits.count == 1)
    }

    @Test func twoEditsCombine() async throws {
        let (world, mac, phone, id) = try await pair()
        try await mac.perform(.saveEdit(id, EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 1)), base: nil))
        world.clock.advance(60)
        try await phone.perform(.saveEdit(id, EditSteps(mono: .init()), base: nil))
        try await world.settle(mac, phone)
        let (review, options, combined) = try await edits(mac)
        #expect(try await edits(phone).0 == review)
        #expect(options.count == 2)
        #expect(await mac.state().photos.first?.shownEdit == phone.state().photos.first?.shownEdit)
        #expect(combined == EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 1), mono: .init()))
        try await phone.perform(.answer(reviewID: review.id, .combineEdits))
        try await world.settle(phone, mac)
        for device in [mac, phone] {
            let state = await device.state()
            #expect(state.reviews.isEmpty && state.photos.first?.edits.count == 3 && state.photos.first?.shown?.steps == combined)
        }
    }

    @Test func oneEditIsChosen() async throws {
        let (world, mac, phone, id) = try await pair()
        try await mac.perform(.saveEdit(id, EditSteps(light: .init(exposure: 0.5)), base: nil))
        try await phone.perform(.saveEdit(id, EditSteps(light: .init(exposure: -0.5)), base: nil))
        try await world.settle(mac, phone)
        let (review, options, combined) = try await edits(phone)
        #expect(combined == nil)
        let shown = await phone.state().photos.first?.shownEdit
        let other = try #require(options.first { $0 != shown })
        try await phone.perform(.answer(reviewID: review.id, .useEdit(other)))
        try await world.settle(phone, mac)
        let state = await mac.state()
        #expect(state.reviews.isEmpty && state.photos.first?.shownEdit == other && state.photos.first?.edits.count == 2)
    }

    @Test func bothEditsStayAsTwoPhotos() async throws {
        let (world, mac, phone, id) = try await pair()
        try await mac.perform(.saveEdit(id, EditSteps(light: .init(exposure: 0.5)), base: nil))
        try await phone.perform(.saveEdit(id, EditSteps(light: .init(exposure: -0.5)), base: nil))
        try await world.settle(mac, phone)
        // Both devices answer the same way at once.
        let (review, options, _) = try await edits(mac)
        try await mac.perform(.answer(reviewID: review.id, .keepBothEdits))
        try await phone.perform(.answer(reviewID: review.id, .keepBothEdits))
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let state = await device.state()
            #expect(state.photos.count == 2 && state.reviews.isEmpty)
            #expect(Set(state.photos.compactMap(\.shownEdit)) == Set(options))
            for photo in state.photos {
                let url = try await device.original(of: photo.id)
                #expect(try Data(contentsOf: url) == Data("photo a".utf8))
            }
        }
        // Erasing one leaves the other its pixels.
        try await mac.perform(.erase([id]))
        try await world.settle(mac, phone)
        try await world.settle(mac, phone)
        let left = try #require(await mac.state().photos.first)
        #expect(try await mac.text(left.id, left.shownEdit).hasPrefix("photo a"))
        #expect(try await Data(contentsOf: mac.original(of: left.id)) == Data("photo a".utf8))
    }

    @Test func revertedAndEdited() async throws {
        let (world, mac, phone, id) = try await pair()
        try await mac.perform(.saveEdit(id, EditSteps(mono: .init()), base: nil))
        try await world.settle(mac, phone)
        try await mac.perform(.showEdit(id, nil))
        try await phone.perform(.saveEdit(id, EditSteps(color: .init(warmth: 1)), base: nil))
        try await world.settle(mac, phone)
        let (review, options, combined) = try await edits(mac)
        #expect(options.contains("original") && combined == nil)
        try await mac.perform(.answer(reviewID: review.id, .useEdit("original")))
        #expect(await mac.state().reviews.isEmpty)
        #expect(await mac.state().photos.first?.shownEdit == nil)
    }

    @Test func differentDetails() async throws {
        let (world, mac, phone, id) = try await pair()
        let date = try #require(CaptureDate(text: "2020-01-02T03:04:05-03:30"))
        try await mac.perform(.setTaken(id, date))
        try await mac.perform(.setCaption(id, "Beach"))
        world.clock.advance(60)
        try await phone.perform(.setCaption(id, "Lake"))
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let review = try #require(await device.state().reviews.first)
            guard case .details(_, let options) = review.question else { throw LibraryError.notFound }
            #expect(options.taken.isEmpty && options.place.isEmpty)
            #expect(Dictionary(uniqueKeysWithValues: options.caption.map { ($0.value, $0.author.device) }) == ["Beach": "Mac", "Lake": "Phone"])
            #expect(options.caption.filter(\.isShown).map(\.value) == [await device.state().photos.first?.caption])
            #expect(await device.state().photos.first?.taken == date)
        }
        let review = try #require(await mac.state().reviews.first)
        await #expect(throws: LibraryError.self) { try await mac.perform(.answer(reviewID: review.id, .useDetails(taken: nil, place: nil, caption: nil))) }
        try await mac.perform(.answer(reviewID: review.id, .useDetails(taken: nil, place: nil, caption: "Beach")))
        try await world.settle(mac, phone)
        #expect(await phone.state().reviews.isEmpty)
        #expect(await phone.state().photos.first?.caption == "Beach")
    }

    @Test func deletedAndChanged() async throws {
        for keeps in [true, false] {
            let (world, mac, phone, id) = try await pair()
            try await mac.perform(.trash([id]))
            world.clock.advance(60)
            try await phone.perform(.setCaption(id, "Lake"))
            try await phone.perform(.addTag([id], "Trips"))
            try await world.settle(mac, phone)
            let review = try #require(await mac.state().reviews.first)
            #expect(await phone.state().reviews == [review])
            guard case .deleted(_, let by, let change, let changed) = review.question else { throw LibraryError.notFound }
            #expect(by.device == "Mac" && change.device == "Phone" && Set(changed) == [.caption, .tags])
            #expect(await mac.state().photos.first?.trashed == nil)
            try await phone.perform(.answer(reviewID: review.id, keeps ? .keepPhoto : .deletePhoto))
            try await world.settle(phone, mac)
            #expect(await mac.state().reviews.isEmpty)
            #expect(await (mac.state().photos.first?.trashed == nil) == keeps)
        }
    }

    /// The Mac erases a photo for good while the iPhone puts it back.
    @Test func erasedAndRestored() async throws {
        for keeps in [true, false] {
            let (world, mac, phone, id) = try await pair()
            try await mac.perform(.trash([id]))
            try await world.settle(mac, phone)
            world.clock.advance(60)
            try await world.atOnce {
                try await mac.perform(.erase([id]))
                try await mac.sync()
            } _: {}
            #expect(await mac.state().photos.isEmpty)
            world.clock.advance(60)
            try await phone.perform(.restore([id]))
            try await world.settle(phone, mac)
            let review = try #require(await mac.state().reviews.first)
            #expect(await phone.state().reviews == [review])
            #expect(await mac.state().photos.first?.trashed == nil)
            guard case .deleted(_, let by, let change, let changed) = review.question else { throw LibraryError.notFound }
            #expect(by.device == "Mac" && change.device == "Phone" && changed == [.restored])
            #expect(change.date > by.date)
            try await mac.perform(.answer(reviewID: review.id, keeps ? .keepPhoto : .deletePhoto))
            try await world.settle(mac, phone)
            for device in [mac, phone] {
                #expect(await device.state().reviews.isEmpty)
                #expect(await (device.state().photos.first?.trashed == nil) == keeps)
            }
            // They know of the erasure now, so nobody asks again.
            try await phone.perform(.trash([id]))
            try await phone.perform(.restore([id]))
            try await world.settle(phone, mac)
            #expect(await mac.state().reviews.isEmpty)
            #expect(await mac.state().photos.first?.trashed == nil)
            #expect(try await mac.text(id) == "thumb of photo a")
        }
    }

    /// One answer for both: that it was changed, and that it was erased.
    @Test func erasedAndChanged() async throws {
        let (world, mac, phone, id) = try await pair()
        try await world.atOnce {
            try await mac.perform(.trash([id]))
            try await mac.perform(.erase([id]))
            try await mac.sync()
        } _: {}
        try await phone.perform(.setCaption(id, "Lake"))
        try await world.settle(phone, mac)
        #expect(await mac.state().photos.first?.caption == "Lake")
        let review = try #require(await mac.state().reviews.first)
        guard case .deleted(_, _, _, [.caption]) = review.question else { throw LibraryError.notFound }
        try await mac.perform(.answer(reviewID: review.id, .keepPhoto))
        try await world.settle(mac, phone)
        #expect(await mac.state().reviews.isEmpty)
        #expect(await phone.state().reviews.isEmpty)
    }

    @Test func deletedAndChangedAlbum() async throws {
        for keeps in [true, false] {
            let (world, mac, phone, id) = try await pair()
            let album = Album.newID()
            try await mac.perform(.makeAlbum(id: album, name: "Lake", kind: .album, parent: nil))
            try await world.settle(mac, phone)
            #expect(await phone.state().albums.map(\.name) == ["Lake"])
            try await mac.perform(.deleteAlbum(album))
            world.clock.advance(60)
            try await phone.perform(.addToAlbum(album, [id]))
            try await world.settle(mac, phone)
            let review = try #require(await mac.state().reviews.first)
            #expect(await phone.state().reviews == [review])
            guard case .deletedAlbum(album, let by, let change) = review.question else { throw LibraryError.notFound }
            #expect(by.device == "Mac" && change.device == "Phone" && change.date > by.date)
            #expect(await mac.state().albums.map(\.photos) == [[id]])
            try await phone.perform(.answer(reviewID: review.id, keeps ? .keepAlbum : .deleteAlbum))
            try await world.settle(phone, mac)
            for device in [mac, phone] {
                #expect(await device.state().reviews.isEmpty)
                #expect(await device.state().albums.map(\.id) == (keeps ? [album] : []))
                #expect(await device.state().photos.map(\.id) == [id])
            }
            guard keeps else { continue }
            // A change after that is no reason to ask again, but a second
            // deletion that didn't know of one is.
            try await phone.perform(.renameAlbum(album, "Lakes"))
            try await world.settle(phone, mac)
            #expect(await mac.state().reviews.isEmpty)
            world.clock.advance(60)
            try await phone.perform(.deleteAlbum(album))
            try await mac.perform(.renameAlbum(album, "Sea"))
            try await world.settle(phone, mac)
            guard case .deletedAlbum(album, let second, _) = try #require(await mac.state().reviews.first).question else { throw LibraryError.notFound }
            #expect(second.device == "Phone" && second.date > by.date)
        }
    }

    /// What someone put into a folder doesn't go with it.
    @Test func deletedAndChangedFolder() async throws {
        let (world, mac, phone, id) = try await pair()
        let folder = Album.newID(), old = Album.newID(), new = Album.newID()
        try await mac.perform(.makeAlbum(id: folder, name: "Trips", kind: .folder, parent: nil))
        try await mac.perform(.makeAlbum(id: old, name: "Sea", kind: .album, parent: folder))
        try await world.settle(mac, phone)
        try await mac.perform(.deleteAlbum(folder))
        try await phone.perform(.renameAlbum(folder, "Journeys"))
        try await phone.perform(.makeAlbum(id: new, name: "Lake", kind: .album, parent: folder))
        try await phone.perform(.addToAlbum(new, [id]))
        try await world.settle(mac, phone)
        #expect(await mac.state().albums.map(\.name).sorted() == ["Journeys", "Lake"])
        let review = try #require(await mac.state().reviews.first)
        try await mac.perform(.answer(reviewID: review.id, .deleteAlbum))
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let state = await device.state()
            #expect(state.reviews.isEmpty && state.albums.map(\.id) == [new])
            #expect(state.albums.first?.parent == nil && state.albums.first?.photos == [id])
        }
    }

    @Test func tagsAndFavoritesDontAsk() async throws {
        let (world, mac, phone, id) = try await pair()
        try await mac.perform(.addTag([id], "Dog"))
        try await world.settle(mac, phone)
        try await mac.perform(.removeTag([id], "Dog"))
        try await mac.perform(.setFavorite([id], true))
        try await phone.perform(.addTag([id], "Cat"))
        try await phone.perform(.setFavorite([id], false))
        try await world.settle(mac, phone)
        #expect(await mac.state().photos == phone.state().photos.map { photo in
            var photo = photo
            photo.onDevice = .all
            return photo
        })
        #expect(await mac.state().photos.first?.tags == ["Cat"])
        #expect(await mac.state().reviews.isEmpty)
    }

    @Test func people() async throws {
        let (world, mac, phone, _) = try await pair()
        func sidecar(_ name: String) -> String {
            """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:digiKam="http://www.digikam.org/ns/1.0/">
            <digiKam:TagsList><rdf:Seq><rdf:li>People/\(name)</rdf:li></rdf:Seq></digiKam:TagsList></rdf:Description></rdf:RDF></x:xmpmeta>
            """
        }
        try world.file("m/b.jpg.xmp", sidecar("Jonas"))
        try world.file("p/c.jpg.xmp", sidecar("Jonas"))
        _ = try await mac.add(world.file("m/b.jpg", "photo b"))
        _ = try await phone.add(world.file("p/c.jpg", "photo c"))
        try await world.settle(mac, phone)
        let review = try #require(await phone.state().reviews.first)
        guard case .samePerson(let a, let b) = review.question else { throw LibraryError.notFound }
        #expect(a != b)
        try await phone.perform(.answer(reviewID: review.id, .mergePeople))
        try await world.settle(phone, mac)
        let state = await mac.state()
        #expect(state.reviews.isEmpty && state.people.count == 1)
        #expect(state.photos.filter { $0.people == state.people.map(\.id) }.count == 2)

        let person = try #require(state.people.first?.id)
        try await mac.perform(.renamePerson(person, "Jonas B."))
        try await phone.perform(.renamePerson(person, "Jonny"))
        try await world.settle(mac, phone)
        let names = try #require(await mac.state().reviews.first)
        guard case .personName(_, let options) = names.question else { throw LibraryError.notFound }
        #expect(options.map(\.value).sorted() == ["Jonas B.", "Jonny"])
        try await mac.perform(.answer(reviewID: names.id, .useName("Jonny")))
        try await world.settle(mac, phone)
        #expect(await phone.state().people.map(\.name) == ["Jonny"])
        #expect(await phone.state().reviews.isEmpty)
    }
}
