import Foundation
import GalleryModel
import SyncKit
import SyncKitUI
import Testing
@testable import GalleryLibrary

/// Turning on sync, and adding and removing devices, with a library that has
/// photos. SyncKit's own tests have the screens and what they say.
@Suite struct SyncTests {
    private func names(_ library: SyncedLibrary) async -> Set<String> { await Set(library.state().photos.map(\.name)) }

    @Test func aLibraryStartsWithoutSync() async throws {
        let world = try World(), secrets = MemorySecrets(), configuration = world.configuration("Mac", secrets: secrets)
        var mac = try await SyncedLibraryOpener(configuration).open()
        #expect(await mac.isNew())
        #expect(await LibrarySync(mac).contents() == nil)
        await mac.begin()
        #expect(await !mac.isNew())
        let photo = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        #expect(await mac.state().sync.phase == .off)
        // Nothing may go that isn't anywhere else.
        #expect(try await mac.freeUpSpace() == 0)
        #expect(await mac.state().sync.storage.freeable == 0)
        await mac.close()

        mac = try await SyncedLibraryOpener(configuration).open()
        #expect(await !mac.isNew())
        #expect(await names(mac) == ["a.jpg"])
        #expect(try world.objects().isEmpty)

        // It all goes up once sync is on.
        let sync = LibrarySync(mac)
        let contents = try #require(await sync.contents())
        #expect(contents.text == "1 photo")
        #expect(contents.bytes == Int64("photo a".count + "thumb of photo a".count + "preview of photo a".count))
        try await sync.start(savedCode: RecoveryCode(), besidesOthers: false)
        try await mac.sync()
        #expect(await mac.state().sync.phase == .idle)
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        #expect(await names(phone) == ["a.jpg"])
        #expect(try await phone.text(photo) == "thumb of photo a")
    }

    /// What `SyncModel` shows and does with a library.
    @MainActor @Test func theScreensFollowTheLibrary() async throws {
        let world = try World(), mac = try await SyncedLibraryOpener(world.configuration("Mac")).open()
        let defaults = try #require(UserDefaults(suiteName: "SyncTests-" + UUID().uuidString))
        let model = SyncModel(app: SyncAppInfo(name: "LocalGallery", tagline: "", content: "photos", isPlural: true), service: LibrarySync(mac), defaults: defaults)
        await model.start()
        #expect(!model.isOn && !model.offersSync && model.foundLibrary == false && model.badge == 0)
        var edits = mac.edits.makeAsyncIterator()
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        #expect(await edits.next() != nil)
        await model.sync()
        #expect(!model.isOn && model.offersSync)
        try await LibrarySync(mac).start(savedCode: RecoveryCode(), besidesOthers: false)
        await model.sync()
        #expect(model.isOn && !model.offersSync && !model.isPaused && model.badge == 0)
        try await mac.transfer()
        #expect(await LibrarySync(mac).transfers() == SyncTransfers())
        let other = SyncModel(app: model.app, service: LibrarySync(try await world.open("Phone")), defaults: defaults)
        await other.start()
        #expect(other.foundLibrary == true)
    }

    @Test(arguments: [true, false]) func aDeviceWithPhotosJoins(keeping: Bool) async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.open("Phone")
        _ = try await mac.add(world.file("a.jpg", "photo a"), world.file("both.jpg", "photo both"))
        _ = try await phone.add(world.file("b.jpg", "photo b"), world.file("both.jpg", "photo both"))
        try await phone.perform(.setFindsTags(false))
        try await mac.sync()
        guard case .addOrRemove(let contents) = await LibrarySync(phone).joinQuestion() else {
            Issue.record("It has to ask about the photos.")
            return
        }
        #expect(contents.text == "2 photos")
        try await world.join(phone, to: mac, keeping: keeping)
        try await world.settle(phone, mac)
        // The same photo on both stays one.
        let all: Set = keeping ? ["a.jpg", "b.jpg", "both.jpg"] : ["a.jpg", "both.jpg"]
        for library in [mac, phone] {
            #expect(await names(library) == all)
            #expect(await library.state().photos.count == all.count)
            for photo in await library.state().photos { #expect(try await library.text(photo.id).hasPrefix("thumb of photo")) }
        }
        #expect(await phone.state().tagging.isOn == !keeping)
    }

    @Test func aRemovedDeviceKeepsItsPhotosWhenItJoinsAgain() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        let id = try await mac.id(of: "Phone")
        _ = try await LibrarySync(mac).remove(id)
        // It doesn't know yet, and imports a photo.
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        await #expect(throws: SyncError.removed) { try await phone.sync() }
        #expect(await names(phone) == ["a.jpg"])
        #expect(await LibrarySync(phone).joinQuestion() == .none)
        try await world.join(phone, to: mac)
        try await world.settle(phone, mac)
        #expect(await names(mac) == ["a.jpg"])
        #expect(try await mac.text(#require(mac.state().photos.first).id) == "thumb of photo a")
    }

    @Test func recovers() async throws {
        let world = try World(), code = RecoveryCode(), mac = try await world.first(code: code)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let new = try await world.open("New Mac", .mac), sync = LibrarySync(new)
        let side = try #require(try await sync.keyringSides(with: code).first)
        _ = try await sync.recover(with: code, keeping: side.onEverySide, keepingEdits: true, side: nil, acceptingLosses: false)
        try await sync.reload()
        try await world.settle(new, mac)
        for device in [mac, new] {
            #expect(await names(device) == ["a.jpg"])
            #expect(await device.engine.devices().count == 2)
        }
    }

    /// Two devices turned on sync at once. One joins the other, with the
    /// original that it had only in the store.
    @Test func twoLibrariesBecomeOne() async throws {
        let world = try World()
        var libraries: [SyncedLibrary] = []
        func start(_ name: String, _ kind: Device.Kind) async throws {
            let library = try await world.start(world.configuration(name, kind))
            _ = try await library.add(world.file(name + ".jpg", "photo " + name))
            try await library.sync()
            #expect(try await library.freeUpSpace() > 0)
            libraries.append(library)
        }
        try await world.atOnce { try await start("Pad", .pad) } _: { try await start("Phone", .phone) }
        let found = try #require(try await libraries[0].syncDocuments().otherVault)
        let joins = libraries[found.wins ? 0 : 1], stays = libraries[found.wins ? 1 : 0]
        try await world.join(joins, to: stays)
        try await world.settle(joins, stays)
        for library in [joins, stays] {
            #expect(await names(library) == ["Pad.jpg", "Phone.jpg"])
            for photo in await library.state().photos {
                let url = try await library.original(of: photo.id)
                #expect(try String(contentsOf: url, encoding: .utf8) == "photo " + photo.name.dropLast(4))
            }
        }
    }

    /// The person turns sync off, goes on with the photos, and joins again.
    @Test func aDeviceKeepsItsPhotosWithoutSync() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac), sync = LibrarySync(phone)
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await world.settle(phone, mac)
        let photo = try #require(await phone.state().photos.first).id
        #expect(try await phone.freeUpSpace() > 0)
        #expect(await sync.filesElsewhere() == 1)

        try await sync.fetchEverything()
        try await sync.turnOff()
        #expect(await phone.state().sync.phase == .off)
        #expect(await phone.state().sync.upload == nil)
        #expect(try await phone.freeUpSpace() == 0)
        #expect(try String(contentsOf: await phone.original(of: photo), encoding: .utf8) == "photo a")
        #expect(await !phone.isNew())

        // Both go on by themselves.
        _ = try await phone.add(world.file("b.jpg", "photo b"))
        try await phone.perform(.setFavorite([photo], true))
        _ = try await mac.add(world.file("c.jpg", "photo c"))
        try await mac.sync()
        #expect(await names(phone) == ["a.jpg", "b.jpg"])
        #expect(await names(mac) == ["a.jpg", "c.jpg"])

        try await world.join(phone, to: mac)
        try await world.settle(phone, mac)
        for library in [mac, phone] {
            #expect(await names(library) == ["a.jpg", "b.jpg", "c.jpg"])
            #expect(await library.state().photos.first { $0.id == photo }?.isFavorite == true)
            for photo in await library.state().photos {
                let original = try await library.original(of: photo.id)
                #expect(try String(contentsOf: original, encoding: .utf8) == "photo " + photo.name.dropLast(4))
            }
        }
        #expect(await phone.state().sync.phase == .idle)
    }

    /// Without the others, only the recovery code opens the library in iCloud.
    @Test func theOnlyDeviceSyncsAgainWithItsCode() async throws {
        let world = try World(), code = RecoveryCode(), mac = try await world.first(code: code), sync = LibrarySync(mac)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        try await sync.turnOff()
        _ = try await mac.add(world.file("b.jpg", "photo b"))
        _ = try await sync.recover(with: code, keeping: [], keepingEdits: true, side: nil, acceptingLosses: false)
        try await sync.reload()
        try await mac.sync()
        #expect(await names(mac) == ["a.jpg", "b.jpg"])
        #expect(try await mac.engine.blobsToUpload().isEmpty)
        #expect(await mac.engine.devices().count == 1)
    }

    /// Originals may go again when they couldn't all be fetched, because then
    /// the device may stay in the library.
    @Test func freesSpaceAfterItCouldntFetchEverything() async throws {
        let world = try World(), connection = TestConnection()
        var configuration = world.configuration("Phone", .phone)
        configuration.store = TestStore(base: configuration.store, connection: connection)
        let phone = try await world.start(configuration)
        _ = try await phone.add(world.file("a.jpg", "photo a"), world.file("b.jpg", "photo bb"))
        try await phone.sync()
        world.clock.advance(120)
        #expect(try await phone.freeUpSpace() == 15)
        let first = try #require(await phone.state().photos.first)
        _ = try await phone.original(of: first.id)
        world.clock.advance(120)
        connection.isOn = false
        await #expect(throws: (any Error).self) { try await LibrarySync(phone).fetchEverything() }
        connection.isOn = true
        #expect(try await phone.freeUpSpace() == first.originalBytes)
    }

    @Test func leavesNoLibraryWhoseOriginalsDontFit() async throws {
        let world = try World()
        var configuration = world.configuration("Phone", .phone)
        configuration.reserve = 0
        let phone = try await world.start(configuration)
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await phone.sync()
        #expect(try await phone.freeUpSpace() == 7)
        try await LibrarySync(phone).fetchEverything()
        #expect(try await phone.engine.blobsElsewhere().isEmpty)
        // It all stays until this device has moved, or the person changes their mind.
        world.clock.advance(120)
        #expect(try await phone.freeUpSpace() == 0)
        await LibrarySync(phone).cancelJoining()
        #expect(try await phone.freeUpSpace() == 7)
        await phone.close()
        configuration.freeSpace = { _ in 6 }
        let small = try await SyncedLibraryOpener(configuration).open()
        await #expect(throws: LibraryError.self) { try await LibrarySync(small).fetchEverything() }
    }

    /// A joined device can't change anything before it has read the library, so
    /// nothing may count as unreadable meanwhile.
    @Test func everyErrorHasASentence() {
        for error in [SyncError.keyringStalemate, .keyringIncomplete, .notOnEverySide("x"), .damaged("x"), .notReady, .incomplete] {
            #expect(!SyncedLibrary.sentence(error).contains("Something went wrong"))
        }
    }
}

/// A build that can't use iCloud.
@Suite struct TestSetupTests {
    private func configuration(_ world: World, store: Bool = true, connection: TestConnection = TestConnection()) throws -> LibraryConfiguration {
        try .test(profile: "a/b", home: world.folder, store: store ? world.folder.appendingPathComponent("store") : nil, defaults: world.defaults(), connection: connection, deviceName: "Mac",
              deviceKind: .mac, reader: TextReader(), renderer: { base, _, _ in base })
    }

    @Test func worksOffline() async throws {
        let world = try World(), connection = TestConnection(), mac = try await world.start(try configuration(world, connection: connection))
        connection.isOn = false
        #expect(try await mac.add(world.file("a.jpg", "photo a")).added.count == 1)
        await #expect(throws: ObjectStoreError.self) { try await mac.sync() }
        connection.isOn = true
        try await mac.sync()
        #expect(await mac.state().sync.phase == .idle)
        #expect(await mac.state().photos.count == 1)
        await mac.close()
    }

    /// A library that syncs through a folder still opens when the app isn't
    /// told of the folder, and goes on when it is again.
    @MainActor @Test func aLibraryStaysWithoutItsFolder() async throws {
        let world = try World(), first = try await world.start(try configuration(world))
        _ = try await first.add(world.file("a.jpg", "photo a"))
        try await first.sync()
        await first.close()

        let alone = try await SyncedLibraryOpener(try configuration(world, store: false)).open()
        #expect(await !alone.isNew())
        #expect(await alone.state().photos.map(\.name) == ["a.jpg"])
        let defaults = try #require(UserDefaults(suiteName: "TestSetupTests-" + UUID().uuidString))
        let model = SyncModel(app: SyncAppInfo(name: "LocalGallery", tagline: "", content: "photos", isPlural: true), service: LibrarySync(alone), defaults: defaults)
        await model.start()
        #expect(model.isOn && !model.isPaused && model.badge == 0 && !model.offersSync)
        // It doesn't say that it's up to date.
        #expect(model.summary.kind == .waits)
        #expect(try await alone.add(world.file("b.jpg", "photo b")).added.count == 1)
        await alone.close()

        let again = try await SyncedLibraryOpener(try configuration(world)).open()
        try await again.sync()
        #expect(await again.state().sync.phase == .idle)
        #expect(try await again.engine.blobsToUpload().isEmpty)
        let phone = try await world.join("Phone", to: again)
        #expect(await Set(phone.state().photos.map(\.name)) == ["a.jpg", "b.jpg"])
    }

    @Test func aLibraryWithoutItsKeyMovesAside() async throws {
        let world = try World(), setup = try configuration(world), mac = try await world.start(setup)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        await mac.close()
        let home = world.folder.appendingPathComponent("a-b")
        try FileManager.default.removeItem(at: home.appendingPathComponent("Keys"))
        let opener = SyncedLibraryOpener(setup)
        await #expect(throws: SyncError.unreadableCopy) { _ = try await opener.open() }
        #expect(await opener.openAsLeft() == nil)
        try await opener.moveAside()
        #expect(try await opener.open().isNew())
        let aside = setup.folder.lastPathComponent + " "
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).contains { $0.hasPrefix(aside) })
    }
}

/// The maps that every device starts a document with. When one of these
/// changes, devices with the old and the new app don't merge anymore.
@Test func theFirstMapsStayTheSame() throws {
    let hashes = try ["photo", "album", "library", "person", "prints"].map { try Layout.genesis($0)?.hash() }
    #expect(hashes == [
        "409e717f07a5bde94c75a32b89a0892a09a960089e3b1c7b2d4ffb794f6c6460",
        "0deeaf14dc8de645e5e66a35ac6812b2ed7f99d5cd2a5e88a96f8d232b298a5b",
        "c68151d4f97bc242fdf74cad61d63990e48847b4a7ced0c7a9b52246bdd76a7c", nil, nil,
    ])
}
