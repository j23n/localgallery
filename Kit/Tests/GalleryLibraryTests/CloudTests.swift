import Foundation
import GalleryModel
import SyncKit
import Testing
@testable import GalleryLibrary

/// Stands for iCloud: a folder that can say no.
actor CloudFolder: CloudStore {
    let base: FolderObjectStore
    private(set) var subscriptions = 0
    var refusal: (any Error)?
    /// Holds up large files.
    var isSlow = false, isFull = false

    init(_ folder: URL) { base = FolderObjectStore(folder: folder) }

    func refuse(_ error: (any Error)?) { refusal = error }
    func slow(_ isSlow: Bool) { self.isSlow = isSlow }
    func fill(_ isFull: Bool) { self.isFull = isFull }
    private func ask() throws { if let refusal { throw refusal } }

    func subscribe() async throws { subscriptions += 1 }
    func startAgain() async throws { refusal = nil }

    func list(_ prefix: String) async throws -> [String] {
        try ask()
        return try await base.list(prefix)
    }
    func get(_ name: String) async throws -> Data {
        try ask()
        return try await base.get(name)
    }
    func create(_ name: String, _ data: Data) async throws {
        try ask()
        if name.hasPrefix("blob/") {
            if isFull { throw ObjectStoreError.unavailable("Your iCloud storage is full") }
            while isSlow { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await base.create(name, data)
    }
    func delete(_ name: String) async throws {
        try ask()
        try await base.delete(name)
    }
    func isStored(_ name: String) async throws -> Bool { try await base.isStored(name) }
}

@Suite struct CloudTests {
    private func start(_ world: World) async throws -> (SyncedLibrary, CloudFolder) {
        var configuration = world.configuration("Mac")
        let cloud = CloudFolder(world.folder.appendingPathComponent("store"))
        configuration.cloud = cloud
        configuration.store = SyncPlaceStore(cloud: cloud, folderName: LibraryConfiguration.placeName, reach: LocalFolderReach(), defaults: try world.defaults())
        return (try await world.start(configuration), cloud)
    }

    @Test(arguments: [true, false]) func waitsUntilThePersonSaysHowToGoOn(isDeleted: Bool) async throws {
        let world = try World(), (mac, cloud) = try await start(world)
        try await mac.sync()
        #expect(await cloud.subscriptions == 1)
        await cloud.refuse(isDeleted ? CloudDataCleared() : CloudAccountChanged())
        // The shared screens tell the person by the error.
        if isDeleted {
            await #expect(throws: CloudDataCleared.self) { try await mac.sync() }
        } else {
            await #expect(throws: CloudAccountChanged.self) { try await mac.sync() }
        }
        try await LibrarySync(mac).startAgain()
        try await mac.sync()
        #expect(await mac.state().sync.phase == .idle)
        #expect(await cloud.subscriptions == 2)
    }

    /// Changes go around while a long upload runs.
    @Test func anUploadHoldsUpNoChange() async throws {
        let world = try World(), (mac, cloud) = try await start(world), phone = try await world.join("Phone", to: mac)
        await cloud.slow(true)
        let photo = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await mac.perform(.setCaption(photo, "Rome"))
        try await mac.syncDocuments()
        await mac.startTransfers()
        try await mac.perform(.setCaption(photo, "Paris"))
        try await mac.syncDocuments()
        try await phone.syncDocuments()
        #expect(await phone.state().photos.first?.caption == "Paris")
        #expect(await mac.state().sync.upload != nil)
        #expect(await mac.state().sync.phase == .idle)
        await cloud.slow(false)
        try await world.settle(mac, phone)
        #expect(await mac.state().sync.upload == nil)
        #expect(try await phone.text(photo) == "thumb of photo a")
    }

    /// The files' trouble stays on the screen, though the changes get through.
    @Test func saysWhenTheStoreIsFull() async throws {
        let world = try World(), (mac, cloud) = try await start(world)
        await cloud.fill(true)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        await #expect(throws: ObjectStoreError.self) { try await mac.sync() }
        try await mac.syncDocuments()
        #expect(await mac.state().sync.phase == .failed("The other devices can’t be reached: Your iCloud storage is full"))
        await cloud.fill(false)
        try await mac.sync()
        #expect(await mac.state().sync.phase == .idle)
    }

    @Test func workAskedForMeanwhileRunsOnceMore() async throws {
        let work = Repeating(), count = Counter()
        for _ in 0..<5 {
            work.start { _ in
                await count.add()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        await work.finish()
        #expect(await count.value == 2)
        work.start { _ in await count.add() }
        await work.finish()
        #expect(await count.value == 3)
        await work.stop()
        work.start { _ in await count.add() }
        await work.finish()
        #expect(await count.value == 3)
    }
}

private actor Counter {
    var value = 0
    func add() { value += 1 }
}
