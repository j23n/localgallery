import Foundation
import GalleryModel
import SyncKit
import SyncKitUI
import Testing
@testable import GalleryLibrary

/// What a device is connected to, as a test says.
private final class TestNetwork: Sendable {
    let changes: AsyncStream<Bool>
    private let continuation: AsyncStream<Bool>.Continuation
    init(isOnCellular: Bool?) {
        (changes, continuation) = AsyncStream.makeStream()
        if let isOnCellular { move(toCellular: isOnCellular) }
    }
    func move(toCellular isOn: Bool) { continuation.yield(isOn) }
}

/// A store that takes no file until a test says so.
private final class SlowStore: ObjectStore, @unchecked Sendable {
    let base: FolderObjectStore
    private let lock = NSLock()
    private var isSlow = false, begun = 0
    init(_ folder: URL) { base = FolderObjectStore(folder: folder) }

    var holdsFiles: Bool {
        get { lock.withLock { isSlow } }
        set { lock.withLock { isSlow = newValue } }
    }
    /// How many files began to go up while it was slow.
    var filesBegun: Int { lock.withLock { begun } }

    func list(_ prefix: String) async throws -> [String] { try await base.list(prefix) }
    func get(_ name: String) async throws -> Data { try await base.get(name) }
    func delete(_ name: String) async throws { try await base.delete(name) }
    func isStored(_ name: String) async throws -> Bool { try await base.isStored(name) }
    func create(_ name: String, _ data: Data) async throws {
        if name.hasPrefix("blob/"), holdsFiles {
            lock.withLock { begun += 1 }
            while holdsFiles { try await Task.sleep(for: .milliseconds(5)) }
        }
        try await base.create(name, data)
    }
}

/// Files wait on cellular data when the person wants that.
@Suite struct CellularTests {
    private func wait(isolation: isolated (any Actor)? = #isolation, until isTrue: () async throws -> Bool) async throws {
        for _ in 0..<2000 where try await !isTrue() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try await isTrue())
    }

    private func files(_ world: World) throws -> Int { try world.objects().count { $0.contains("blob/") } }

    private func phone(_ world: World, on network: TestNetwork, store: SlowStore? = nil, secrets: MemorySecrets = MemorySecrets()) -> LibraryConfiguration {
        var configuration = world.configuration("Phone", .phone, secrets: secrets)
        configuration.cellular = { network.changes }
        if let store { configuration.store = store }
        return configuration
    }

    @Test func filesGoUpUnlessThePersonTurnsItOff() async throws {
        let world = try World(), phone = try await world.start(phone(world, on: TestNetwork(isOnCellular: true)))
        #expect(await phone.state().sync.uploadsOnCellular)
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await phone.sync()
        #expect(try files(world) == 3)
        #expect(await !phone.state().sync.holdsUploads)
    }

    @Test func filesWaitButChangesAndDownloadsGoOn() async throws {
        let world = try World(), mac = try await world.first(), network = TestNetwork(isOnCellular: true)
        let phone = try await world.join(phone(world, on: network), to: mac), sync = LibrarySync(phone)
        try await phone.setUploadsOnCellular(false)
        try await wait { await phone.isOnCellular == true }
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let before = try files(world)
        let photo = try #require(try await phone.add(world.file("b.jpg", "photo b")).added.first)
        try await phone.perform(.setFavorite([photo], true))
        try await phone.sync()
        try await mac.sync()
        #expect(try files(world) == before)
        // The other device knows of the photo.
        #expect(await mac.state().photos.first { $0.id == photo }?.isFavorite == true)
        let other = try #require(await phone.state().photos.first { $0.id != photo })
        #expect(other.onDevice == [.thumb, .preview])
        #expect(await phone.state().sync.holdsUploads)
        #expect(await sync.transfers().uploadsLeft == 3)
        // It's the only copy still.
        #expect(try await phone.freeUpSpace() == 0)
        await #expect(throws: ObjectStoreError.self) { try await sync.transfer() }

        // On Wi-Fi they go up without anything else.
        network.move(toCellular: false)
        try await wait { try files(world) == before + 3 }
        await phone.uploads.finish()
        try await sync.transfer()
        let done = await phone.state().sync
        #expect(done.upload == nil && !done.holdsUploads)
        try await mac.sync()
        #expect(try await mac.text(photo) == "thumb of photo b")
    }

    @Test func anUploadStopsWhenWiFiDrops() async throws {
        let world = try World(), network = TestNetwork(isOnCellular: false), store = SlowStore(world.folder.appendingPathComponent("store"))
        let phone = try await world.start(phone(world, on: network, store: store))
        try await phone.setUploadsOnCellular(false)
        try await wait { await phone.isOnCellular == false }
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        store.holdsFiles = true
        try await phone.syncDocuments()
        await phone.startTransfers()
        try await wait { store.filesBegun > 0 }
        network.move(toCellular: true)
        // It ends although the store still doesn't answer.
        await phone.uploads.finish()
        try await wait { await phone.state().sync.holdsUploads }
        #expect(await phone.state().sync.phase == .idle)
        store.holdsFiles = false
        try await phone.sync()
        #expect(try files(world) == 0)

        // The person can have them go up right away.
        try await phone.setUploadsOnCellular(true)
        #expect(await !phone.state().sync.holdsUploads)
        await phone.uploads.finish()
        #expect(try files(world) == 3)
    }

    @Test func nothingGoesUpUntilTheDeviceKnowsWhatItIsOn() async throws {
        let world = try World(), network = TestNetwork(isOnCellular: nil), phone = try await world.start(phone(world, on: network))
        try await phone.setUploadsOnCellular(false)
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await phone.sync()
        #expect(try files(world) == 0)
        // There's nothing to say about it yet.
        #expect(await !phone.state().sync.holdsUploads)
        network.move(toCellular: false)
        try await wait { try files(world) == 3 }
    }

    /// Or a Mac would stay awake for an upload that never comes.
    @Test func nothingWaitsWhileSyncIsOff() async throws {
        let world = try World(), network = TestNetwork(isOnCellular: false), library = try await SyncedLibraryOpener(phone(world, on: network)).open()
        _ = try await library.add(world.file("a.jpg", "photo a"))
        try await library.setUploadsOnCellular(false)
        #expect(await library.state().sync.upload == nil)
        // Not an empty set, which would say that everything has gone up.
        #expect(await library.waiting == nil)
        network.move(toCellular: true)
        try await wait { await library.isOnCellular == true }
        #expect(await !library.state().sync.holdsUploads)
    }

    @Test func remembersTheChoice() async throws {
        let world = try World(), secrets = MemorySecrets()
        let library = try await world.start(phone(world, on: TestNetwork(isOnCellular: true), secrets: secrets))
        try await library.setUploadsOnCellular(false)
        await library.close()
        let again = try await SyncedLibraryOpener(phone(world, on: TestNetwork(isOnCellular: true), secrets: secrets)).open()
        #expect(await !again.state().sync.uploadsOnCellular)
    }

    /// The shared screens say why files wait, and that they no longer do.
    @MainActor @Test func theScreensSayWhyFilesWait() async throws {
        let world = try World(), network = TestNetwork(isOnCellular: true), phone = try await world.start(phone(world, on: network))
        try await phone.setUploadsOnCellular(false)
        let defaults = try world.defaults()
        let model = SyncModel(app: SyncAppInfo(name: "LocalGallery", tagline: "", content: "photos", isPlural: true), service: LibrarySync(phone), defaults: defaults)
        _ = try await phone.add(world.file("a.jpg", "photo a"))
        try await wait { await phone.isOnCellular == true }
        await model.syncWithFiles()
        let headline = try #require(model.headline)
        #expect(headline.kind == .waits && headline.title == "3 files left to upload")
        #expect(headline.detail == "Uploads wait while this \(SyncText.deviceNoun) is on cellular data or a personal hotspot.")
        // Nobody has to do anything about it.
        #expect(!model.isPaused && model.badge == 0)
        network.move(toCellular: false)
        try await wait { try files(world) == 3 }
        await model.syncWithFiles()
        #expect(model.headline?.kind == .good)
    }
}
