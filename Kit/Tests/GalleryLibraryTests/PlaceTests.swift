import Foundation
import GalleryModel
import SyncKit
import SyncKitUI
import Testing
@testable import GalleryLibrary

/// Folders whose files don't say when they have gone up.
private struct SilentReach: FolderReach {
    let base = LocalFolderReach()
    func bookmark(_ folder: URL) throws -> Data { try base.bookmark(folder) }
    func open(_ bookmark: Data) throws -> (folder: URL, renewed: Data?) { try base.open(bookmark) }
    func close(_ folder: URL) {}
    func files(inside folder: URL) -> any FolderAccess { base.files(inside: folder) }
    func place(of folder: URL) -> String? { nil }
    func tellsUploads(_ folder: URL) -> Bool { false }
}

/// A library in a folder that the person picked.
@Suite struct PlaceTests {
    private func configuration(_ world: World, _ name: String, _ kind: Device.Kind = .mac, reach: any FolderReach = LocalFolderReach()) throws -> LibraryConfiguration {
        var result = world.configuration(name, kind)
        result.store = SyncPlaceStore(cloud: nil, folderName: LibraryConfiguration.placeName, reach: reach, defaults: try world.defaults())
        return result
    }

    private func pick(_ world: World, _ configuration: LibraryConfiguration) throws {
        let folder = world.folder.appendingPathComponent("Picked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let places = try #require(configuration.places)
        try places.tryFolder(folder)
        try places.makeFolder()
        places.keep()
    }

    /// Two devices, with a photo from the first one on both.
    private func devices(_ world: World, reach: any FolderReach = LocalFolderReach()) async throws -> (mac: SyncedLibrary, phone: SyncedLibrary) {
        let first = try configuration(world, "Mac", reach: reach), second = try configuration(world, "Phone", .phone, reach: reach)
        for device in [first, second] { try pick(world, device) }
        let mac = try await world.start(first)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let phone = try await world.join(second, to: mac)
        try await world.settle(mac, phone)
        return (mac, phone)
    }

    @Test func aBuildWithoutCloudSyncsOnceAFolderIsPicked() async throws {
        let world = try World(), setup = try configuration(world, "Mac"), mac = try await SyncedLibraryOpener(setup).open(), service = LibrarySync(mac)
        #expect(await !service.hasStore && !setup.hasStore)
        #expect(service.cloud == nil && service.places?.hasCloud == false)
        try pick(world, setup)
        #expect(await service.hasStore && setup.hasStore)
    }

    @Test func devicesMeetInTheFolder() async throws {
        let world = try World(), (_, phone) = try await devices(world)
        #expect(await phone.state().photos.map(\.name) == ["a.jpg"])
        let photo = try #require(await phone.state().photos.first)
        #expect(try await phone.text(photo.id) == "thumb of photo a")
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.path).contains("store") == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: world.folder.appendingPathComponent("Picked").path) == ["LocalGallery Sync"])
    }

    /// The folder may be on this device only. Then an original that's deleted
    /// here would be gone.
    @Test(arguments: [true, false]) func originalsStayWhereTheFolderCantTellThatTheyreUp(tells: Bool) async throws {
        let world = try World(), (mac, phone) = try await devices(world, reach: tells ? LocalFolderReach() : SilentReach())
        let photo = try #require(await phone.state().photos.first)
        _ = try await phone.original(of: photo.id)
        world.clock.advance(120)
        try await world.settle(mac, phone)
        #expect(await phone.state().sync.storage.freeable == (tells ? 7 : 0))
        #expect(try await phone.freeUpSpace() == (tells ? 7 : 0))
        #expect(await phone.state().photos.first?.onDevice == (tells ? [.thumb, .preview] : .all))
    }

    @Test func saysWhatItsOwnFilesTake() async throws {
        let world = try World(), mac = try await world.first(), folder = await SealedShelf.folder(of: mac.configuration.folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 5000).write(to: folder.appendingPathComponent("face"))
        await mac.keep()
        await mac.leave()
        let files = await [CatalogIndex.folder(of: mac.configuration.folder), KeptState.file(of: mac.configuration.folder)], kept = SyncStoragePart("Index for a quick start", files: files)
        #expect(files.allSatisfy { SyncStoragePart("", files: [$0]).bytes > 0 })
        #expect(await LibrarySync(mac).ownStorage() == [SyncStoragePart("Pictures of faces", bytes: 5000), kept])
    }

    /// Pushes come from iCloud alone.
    @Test func asksForPushesOnlyInTheCloud() async throws {
        let world = try World(), cloud = CloudFolder(world.folder.appendingPathComponent("store"))
        var setup = try configuration(world, "Mac")
        setup.cloud = cloud
        try pick(world, setup)
        try await world.start(setup).sync()
        #expect(await cloud.subscriptions == 0)
    }
}
