import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

@Suite struct LibraryTests {
    @Test func importsAndReadsBack() async throws {
        let world = try World(), mac = try await world.first()
        let a = try world.file("IMG_1.JPG", "photo one"), bad = try world.file("notes.jpg", "notes")
        try world.file("IMG_1.JPG.xmp", """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description xmlns:digiKam="http://www.digikam.org/ns/1.0/">
            <digiKam:TagsList><rdf:Seq><rdf:li>Objects/Dog</rdf:li><rdf:li>People/Ada</rdf:li></rdf:Seq></digiKam:TagsList></rdf:Description></rdf:RDF></x:xmpmeta>
            """)
        let progress = try await mac.add(a.deletingLastPathComponent())
        #expect(progress.done == 2 && progress.total == 2 && progress.added.count == 1)
        #expect(progress.failed == [.init(name: bad.lastPathComponent, reason: "It isn’t a photo.")])
        let state = await mac.state(), photo = try #require(state.photos.first)
        #expect(photo.name == "IMG_1.JPG" && photo.tags == ["Objects/Dog"] && photo.onDevice == .all && photo.originalBytes == 9)
        #expect(photo.taken?.offset == 7200)
        #expect(state.people.map(\.name) == ["Ada"] && photo.people == state.people.map(\.id))
        #expect(try await mac.text(photo.id) == "thumb of photo one")
        let url = try await mac.original(of: photo.id)
        #expect(url.lastPathComponent == "IMG_1.JPG")
        #expect(try Data(contentsOf: url) == Data("photo one".utf8))
        await mac.release(url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        // The same content under another name is the same photo.
        #expect(try await mac.add(world.file("copy.jpg", "photo one")).added.isEmpty)
        #expect(await mac.state().photos.count == 1)
    }

    @Test func opensAgain() async throws {
        let world = try World(), secrets = MemorySecrets(), configuration = world.configuration("Mac", secrets: secrets)
        let mac = try await world.start(configuration)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        await mac.close()
        let again = try await SyncedLibraryOpener(configuration).open()
        #expect(await again.state().photos.map(\.name) == ["a.jpg"])
    }

    /// More documents than are read at the same time, of every kind.
    @Test func opensALargerLibraryAsItWas() async throws {
        let world = try World(), secrets = MemorySecrets(), configuration = world.configuration("Mac", secrets: secrets)
        let mac = try await world.start(configuration), album = Album.newID(), person = Person.newID()
        for number in 0..<230 { try world.file("photos/\(number).jpg", "photo \(number)") }
        let photos = try await mac.add(world.folder.appendingPathComponent("files/photos")).added
        #expect(photos.count == 230)
        try await mac.perform(.makeAlbum(id: album, name: "Trip", kind: .album, parent: nil))
        try await mac.perform(.addToAlbum(album, Array(photos.prefix(120))))
        try await mac.perform(.addPerson(Array(photos.suffix(60)), .new(id: person, name: "Ada")))
        try await mac.perform(.trash(Array(photos.prefix(3))))
        let before = await mac.state()
        await mac.close()
        let again = try await SyncedLibraryOpener(configuration).open().state()
        #expect(again.photos == before.photos && again.albums == before.albums && again.people == before.people)
    }

    @Test func keepsChangesMadeWhileItReadsEverything() async throws {
        let world = try World(), mac = try await world.first()
        for number in 0..<230 { try world.file("photos/\(number).jpg", "photo \(number)") }
        let photos = try await mac.add(world.folder.appendingPathComponent("files/photos")).added
        let reload = Task { for _ in 0..<5 { try await LibrarySync(mac).reload() } }
        for photo in photos { try await mac.perform(.setCaption(photo, "of " + photo)) }
        try await reload.value
        let state = await mac.state()
        #expect(state.photos.count == 230 && state.photos.allSatisfy { $0.caption == "of " + $0.id && $0.onDevice == .all })
    }

    @Test func hiddenMemoriesAreHiddenOnAllDevices() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        try await mac.perform(.setMemoriesHidden(["days/2024-05-10", "on/12-23"], true))
        try await phone.perform(.setMemoriesHidden(["album/album:a"], true))
        try await world.settle(mac, phone)
        #expect(await mac.state().hiddenMemories == ["days/2024-05-10", "on/12-23", "album/album:a"])
        try await phone.perform(.setMemoriesHidden(["on/12-23"], false))
        try await world.settle(mac, phone)
        #expect(await mac.state().hiddenMemories == ["days/2024-05-10", "album/album:a"])
    }

    @Test func aPhoneGetsPicturesAndFetchesOriginals() async throws {
        let world = try World(), mac = try await world.first()
        let id = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await mac.sync()
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        let photo = try #require(await phone.state().photos.first)
        #expect(photo.id == id && photo.onDevice == [.thumb, .preview])
        #expect(await phone.engine.devices().map(\.name).sorted() == ["Mac", "Phone"])
        let url = try await phone.original(of: id)
        #expect(try Data(contentsOf: url) == Data("photo a".utf8))
        #expect(await phone.state().photos.first?.onDevice == .all)
    }

    @Test func twoDevicesImportOnePhoto() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let file = try world.file("a.jpg", "photo a")
        _ = try await mac.add(file)
        _ = try await phone.add(file)
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let state = await device.state()
            #expect(state.photos.count == 1 && state.reviews.isEmpty)
        }
    }

    @Test func albums() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let a = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        let b = try #require(try await phone.add(world.file("b.jpg", "photo b")).added.first)
        try await mac.perform(.makeAlbum(id: "album:11111111-1111-4111-8111-111111111111", name: "Trips", kind: .folder, parent: nil))
        try await mac.perform(.makeAlbum(id: "album:22222222-2222-4222-8222-222222222222", name: "Rome", kind: .album, parent: "album:11111111-1111-4111-8111-111111111111"))
        try await world.settle(mac, phone)
        try await mac.perform(.addToAlbum("album:22222222-2222-4222-8222-222222222222", [a]))
        world.clock.advance(1)
        try await phone.perform(.addToAlbum("album:22222222-2222-4222-8222-222222222222", [b]))
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let rome = await device.state().albums.first { $0.name == "Rome" }
            #expect(rome?.photos == [a, b] && rome?.parent == "album:11111111-1111-4111-8111-111111111111")
        }
        try await mac.perform(.trash([a]))
        #expect(await mac.state().albums.first { $0.name == "Rome" }?.photos == [b])
        await #expect(throws: LibraryError.self) { try await mac.perform(.moveAlbum("album:11111111-1111-4111-8111-111111111111", to: AlbumSpot(parent: "album:11111111-1111-4111-8111-111111111111"))) }
        try await mac.perform(.deleteAlbum("album:11111111-1111-4111-8111-111111111111"))
        #expect(await mac.state().albums.isEmpty)
        #expect(await mac.state().photos.count == 2)
    }

    @Test func makesAnAlbumWithANewID() async throws {
        let world = try World(), mac = try await world.first()
        // Enough of them that some have letters for sure.
        for number in 1...5 {
            let id = Album.newID()
            try await mac.perform(.makeAlbum(id: id, name: "Album \(number)", kind: .album, parent: nil))
            #expect(await mac.state().albums.contains { $0.id == id })
        }
    }

    /// The names in the tree, with what's in a folder in brackets.
    private func names(_ nodes: [AlbumNode]) -> String {
        nodes.map { $0.album.kind == .folder ? "\($0.album.name)(\(names($0.children)))" : $0.album.name }.joined(separator: " ")
    }

    @Test func movesAlbumsAndRemovesFolders() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        var ids: [String: String] = [:]
        for (name, kind, parent) in [("Trips", Album.Kind.folder, nil), ("2025", .folder, "Trips"), ("Rome", .album, "2025"), ("Oslo", .album, "2025"), ("Cats", .album, nil)] {
            let id = Album.newID()
            ids[name] = id
            world.clock.advance(1)
            try await mac.perform(.makeAlbum(id: id, name: name, kind: kind, parent: parent.flatMap { ids[$0] }))
        }
        #expect(names(await mac.state().albumTree()) == "Trips(2025(Rome Oslo)) Cats")
        try await world.settle(mac, phone)

        // Each device moves another one, and both moves count.
        try await mac.perform(.moveAlbum(#require(ids["Oslo"]), to: AlbumSpot(parent: ids["2025"], before: ids["Rome"])))
        try await phone.perform(.moveAlbum(#require(ids["Cats"]), to: AlbumSpot(before: ids["Trips"])))
        try await world.settle(mac, phone)
        for device in [mac, phone] { #expect(names(await device.state().albumTree()) == "Cats Trips(2025(Oslo Rome))") }

        // An album that the phone puts into the folder meanwhile isn't lost.
        try await mac.perform(.removeFolder(#require(ids["2025"])))
        #expect(names(await mac.state().albumTree()) == "Cats Trips(Oslo Rome)")
        try await phone.perform(.moveAlbum(#require(ids["Cats"]), to: AlbumSpot(parent: ids["2025"])))
        try await world.settle(mac, phone)
        for device in [mac, phone] { #expect(names(await device.state().albumTree()) == "Trips(Oslo Rome) Cats") }
        await #expect(throws: LibraryError.self) { try await mac.perform(.removeFolder(#require(ids["Rome"]))) }
        await #expect(throws: LibraryError.self) { try await mac.perform(.moveAlbum(#require(ids["Rome"]), to: AlbumSpot(parent: ids["Cats"]))) }
    }

    @Test func foldersMovedIntoEachOtherStayReachable() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let a = "album:11111111-1111-4111-8111-111111111111", b = "album:22222222-2222-4222-8222-222222222222"
        for id in [a, b] { try await mac.perform(.makeAlbum(id: id, name: id, kind: .folder, parent: nil)) }
        try await world.settle(mac, phone)
        try await mac.perform(.moveAlbum(a, to: AlbumSpot(parent: b)))
        try await phone.perform(.moveAlbum(b, to: AlbumSpot(parent: a)))
        try await world.settle(mac, phone)
        for device in [mac, phone] {
            let state = await device.state()
            #expect(state.albums.first { $0.id == a }?.parent == nil)
            #expect(state.albums.first { $0.id == b }?.parent == a)
        }
    }

    @Test func recentlyDeleted() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let file = try world.file("a.jpg", "photo a"), id = try #require(try await mac.add(file).added.first)
        try await world.settle(mac, phone)
        try await phone.perform(.trash([id]))
        try await world.settle(phone, mac)
        #expect(await mac.state().photos.first?.trashed != nil)
        try await mac.perform(.restore([id]))
        #expect(await mac.state().photos.first?.trashed == nil)
        try await mac.perform(.trash([id]))
        world.clock.advance(31 * 86400)
        try await world.settle(mac, phone)
        #expect(await mac.state().photos.isEmpty)
        #expect(await phone.state().photos.isEmpty)
        // It was erased, so the same file comes in as another photo.
        let again = try #require(try await mac.add(file).added.first)
        #expect(again != id)
        #expect(await mac.state().photos.map(\.id) == [again])
    }
}

@Suite struct ExifTextTests {
    @Test func dates() {
        #expect(ExifText.date("2026:07:01 12:00:00", offset: "+02:00")?.text == "2026-07-01T12:00:00+02:00")
        #expect(ExifText.date("2026:07:01 12:00:00", offset: nil)?.text == "2026-07-01T12:00:00+00:00")
        #expect(ExifText.date("0000:00:00 00:00:00", offset: nil) == nil)
        #expect(ExifText.quickTimeDate("2026-07-01T12:00:00-0330")?.text == "2026-07-01T12:00:00-03:30")
        #expect(ExifText.quickTimeDate("2026-07-01T12:00:00Z")?.offset == 0)
    }

    @Test func places() {
        #expect(ExifText.place("+48.1372+011.5755+520.000/") == Place(latitude: 48.1372, longitude: 11.5755))
        #expect(ExifText.place("-33.8568+151.2153/") == Place(latitude: -33.8568, longitude: 151.2153))
        #expect(ExifText.place("+00.0000+000.0000/") == nil)
    }

    @Test func cameras() {
        #expect(ExifText.camera(make: "Canon", model: "Canon EOS R5") == "Canon EOS R5")
        #expect(ExifText.camera(make: "FUJIFILM", model: "X100V") == "FUJIFILM X100V")
        #expect(ExifText.camera(make: "Apple", model: "iPhone 17") == "iPhone 17")
        #expect(ExifText.camera(make: nil, model: nil) == nil)
    }
}

@Suite struct PictureTests {
    /// Every state costs a large library a lot of time, and the pictures wait.
    @Test func picturesThatArriveTogetherMakeOneState() async throws {
        let world = try World(), mac = try await world.first()
        for number in 0..<20 { _ = try await mac.add(world.file("\(number).jpg", "photo \(number)")) }
        try await mac.sync()
        let phone = try await world.join("Phone", to: mac)
        #expect(await phone.state().photos.count { $0.onDevice.isEmpty } == 20)
        let counting = Task {
            var states = 0
            for await state in phone.updates() {
                states += 1
                if state.photos.allSatisfy({ $0.onDevice == .thumb }) { break }
            }
            return states
        }
        try await withThrowingTaskGroup(of: String.self) { group in
            for photo in await phone.state().photos { group.addTask { try await phone.text(photo.id) } }
            for try await text in group { #expect(text.hasPrefix("thumb of")) }
        }
        // One is the state from before.
        #expect(await counting.value < 8)
    }

    @Test func editsOfflineWithoutTheOriginal() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let id = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await world.settle(mac, phone)
        #expect(await phone.state().photos.first?.onDevice == [.thumb, .preview])
        try FileManager.default.moveItem(at: world.folder.appendingPathComponent("store"), to: world.folder.appendingPathComponent("away"))
        try await phone.perform(.saveEdit(id, EditSteps(mono: .init()), base: nil))
        let edit = await phone.state().photos.first?.shownEdit
        #expect(try await phone.text(id, edit) == #"preview of photo a {"mono":{"strength":1}} 400"#)
    }

    @Test func aPictureComesLaterThanItsPhoto() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        // The Mac's pictures stay behind while its changes go out.
        let blobs = world.folder.appendingPathComponent("store/blob"), away = world.folder.appendingPathComponent("away")
        let id = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await mac.sync()
        try FileManager.default.moveItem(at: blobs, to: away)
        try await phone.sync()
        #expect(await phone.state().photos.map(\.id) == [id])
        async let picture = phone.text(id)
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.moveItem(at: away, to: blobs)
        try await phone.sync()
        #expect(try await picture == "thumb of photo a")
    }
}
