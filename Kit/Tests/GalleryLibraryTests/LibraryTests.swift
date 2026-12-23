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
        let opener = SyncedLibraryOpener(configuration), mac = try await opener.startEmpty(savedCode: opener.newRecoveryCode()) as! SyncedLibrary
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        await mac.close()
        let again = try #require(try await SyncedLibraryOpener(configuration).open() as? SyncedLibrary)
        #expect(await again.state().photos.map(\.name) == ["a.jpg"])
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
        #expect(await phone.state().devices.map(\.name).sorted() == ["Mac", "Phone"])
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
        await #expect(throws: LibraryError.self) { try await mac.perform(.moveAlbum("album:11111111-1111-4111-8111-111111111111", parent: "album:11111111-1111-4111-8111-111111111111")) }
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

    @Test func foldersMovedIntoEachOtherStayReachable() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let a = "album:11111111-1111-4111-8111-111111111111", b = "album:22222222-2222-4222-8222-222222222222"
        for id in [a, b] { try await mac.perform(.makeAlbum(id: id, name: id, kind: .folder, parent: nil)) }
        try await world.settle(mac, phone)
        try await mac.perform(.moveAlbum(a, parent: b))
        try await phone.perform(.moveAlbum(b, parent: a))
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

@Suite struct TestSetupTests {
    @Test func opensAgainWithItsKeys() async throws {
        let world = try World()
        let configuration = LibraryConfiguration.test(profile: "a/b", home: world.folder, store: world.folder.appendingPathComponent("store"), deviceName: "Mac",
                                                      deviceKind: .mac, reader: TextReader(), renderer: { base, _, _ in base })
        let opener = SyncedLibraryOpener(configuration), mac = try await opener.startEmpty(savedCode: opener.newRecoveryCode()) as! SyncedLibrary
        await mac.close()
        #expect(try await SyncedLibraryOpener(configuration).open() != nil)
    }

    @Test func worksOffline() async throws {
        let world = try World(), connection = TestConnection()
        let opener = SyncedLibraryOpener(.test(profile: "main", home: world.folder, store: world.folder.appendingPathComponent("store"), connection: connection,
                                               deviceName: "Mac", deviceKind: .mac, reader: TextReader(), renderer: { base, _, _ in base }))
        let mac = try await opener.startEmpty(savedCode: opener.newRecoveryCode()) as! SyncedLibrary
        connection.isOn = false
        #expect(try await mac.add(world.file("a.jpg", "photo a")).added.count == 1)
        await #expect(throws: LibraryError.self) { try await mac.sync() }
        connection.isOn = true
        try await mac.sync()
        #expect(await mac.state().sync.phase == .idle)
        #expect(await mac.state().photos.count == 1)
        await mac.close()
    }

    @Test func recovers() async throws {
        let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), code = await first.newRecoveryCode()
        let mac = try await first.startEmpty(savedCode: code) as! SyncedLibrary
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let second = SyncedLibraryOpener(world.configuration("New Mac"))
        await #expect(throws: LibraryError.wrongCode) { _ = try await second.recover(code: "nonsense") }
        let new = try await second.recover(code: code) as! SyncedLibrary
        try await world.settle(new, mac)
        for device in [mac, new] {
            #expect(await device.state().photos.map(\.name) == ["a.jpg"])
            #expect(await device.state().devices.count == 2)
        }
    }

    @Test func aNewRecoveryCodeReplacesTheOldOne() async throws {
        let world = try World(), first = SyncedLibraryOpener(world.configuration("Mac")), old = await first.newRecoveryCode()
        let mac = try await first.startEmpty(savedCode: old) as! SyncedLibrary, new = await first.newRecoveryCode()
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        for wrong in ["nonsense", new] {
            await #expect(throws: LibraryError.wrongCode) { try await mac.checkRecoveryCode(wrong) }
            await #expect(throws: LibraryError.wrongCode) { try await mac.changeRecoveryCode(from: wrong, to: await first.newRecoveryCode()) }
        }
        try await mac.checkRecoveryCode(old.lowercased())
        try await mac.changeRecoveryCode(from: old, to: new)
        // Again, as after an error that came too late.
        try await mac.changeRecoveryCode(from: old, to: new)
        try await mac.checkRecoveryCode(new)
        await #expect(throws: LibraryError.wrongCode) { try await mac.checkRecoveryCode(old) }
        let second = SyncedLibraryOpener(world.configuration("New Mac"))
        await #expect(throws: LibraryError.wrongCode) { _ = try await second.recover(code: old) }
        let recovered = try await second.recover(code: new) as! SyncedLibrary
        try await world.settle(recovered, mac)
        #expect(await recovered.state().photos.map(\.name) == ["a.jpg"])
    }
}

@Suite struct PictureTests {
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
