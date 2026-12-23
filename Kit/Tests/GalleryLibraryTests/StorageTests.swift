import Foundation
import GalleryModel
import SyncKit
import Testing
@testable import GalleryLibrary

/// A disk that gets as full as a test wants.
private final class Disk: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64
    init(_ bytes: Int64) { self.bytes = bytes }
    var free: Int64 {
        get { lock.withLock { bytes } }
        set { lock.withLock { bytes = newValue } }
    }
}

@Suite struct StorageTests {
    private func join(_ world: World, _ name: String, _ kind: Device.Kind, disk: Disk, reserve: Int64 = 1000, to other: SyncedLibrary) async throws -> SyncedLibrary {
        var configuration = world.configuration(name, kind)
        configuration.freeSpace = { _ in disk.free }
        configuration.reserve = reserve
        return try await world.join(SyncedLibraryOpener(configuration), name, to: other)
    }

    @Test func freesOriginalsThatHaveGoneUp() async throws {
        let world = try World(), mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let photo = try #require(try await phone.add(world.file("a.jpg", "photo a")).added.first)
        // It's the only copy still.
        #expect(try await phone.freeUpSpace() == 0)
        #expect(await phone.state().sync.storage.freeable == 0)
        try await world.settle(mac, phone)
        #expect(await phone.state().sync.storage == DeviceStorage(keepsOriginals: false, freeable: 7))
        let before = await phone.state().sync.localBytes
        #expect(try await phone.freeUpSpace() == 7)
        var state = await phone.state()
        #expect(state.photos.first?.onDevice == [.thumb, .preview] && state.sync.storage.freeable == 0 && state.sync.localBytes == before - 7)
        // It comes back when it's opened, and stays while it's read.
        let url = try await phone.original(of: photo)
        #expect(try Data(contentsOf: url) == Data("photo a".utf8))
        #expect(try await phone.freeUpSpace() == 0)
        world.clock.advance(120)
        #expect(try await phone.freeUpSpace() == 7)
        state = await mac.state()
        #expect(state.photos.first?.onDevice == .all)
    }

    @Test func aFullPhoneLetsGoOfTheOldestFirst() async throws {
        let world = try World(), mac = try await world.first(), disk = Disk(10_000)
        let phone = try await join(world, "Phone", .phone, disk: disk, to: mac)
        let old = try #require(try await phone.add(world.file("a.jpg", "photo a")).added.first)
        let new = try #require(try await phone.add(world.file("b.jpg", "photo b")).added.first)
        try await phone.perform(.setTaken(old, CaptureDate(text: "2020-07-01T12:00:00+02:00")))
        try await world.settle(mac, phone)
        func here() async -> [String: PictureSizes] { await Dictionary(uniqueKeysWithValues: phone.state().photos.map { ($0.id, $0.onDevice) }) }
        #expect(await here() == [old: .all, new: .all])
        // A little too full: one original is enough.
        disk.free = 1000 + 200 - 7
        try await phone.sync()
        #expect(await here() == [old: .all, new: .all])
        disk.free = 999
        try await phone.sync()
        // The previews of both don't make up for it, so all that can go goes.
        #expect(await here() == [old: .thumb, new: .thumb])
        // It fetches no previews until there's room for them.
        _ = try await mac.add(world.file("c.jpg", "photo c"))
        try await world.settle(mac, phone)
        #expect(await phone.state().photos.allSatisfy { $0.onDevice == .thumb })
        #expect(try await phone.text(new, nil, .preview) == "preview of photo b")
        disk.free = 10_000
        try await world.settle(mac, phone)
        #expect(await phone.state().photos.allSatisfy { $0.onDevice == [.thumb, .preview] })
        #expect(await mac.state().photos.allSatisfy { $0.onDevice == .all })
    }

    @Test func freesNoMoreThanItNeeds() async throws {
        let world = try World(), mac = try await world.first(), disk = Disk(10_000)
        let phone = try await join(world, "Phone", .phone, disk: disk, reserve: 10, to: mac)
        let old = try #require(try await phone.add(world.file("a.jpg", "photo a")).added.first)
        let new = try #require(try await phone.add(world.file("b.jpg", "photo b")).added.first)
        try await phone.perform(.setTaken(old, CaptureDate(text: "2020-07-01T12:00:00+02:00")))
        try await world.settle(mac, phone)
        // 5 bytes are missing, and an original has 7.
        disk.free = 7
        try await phone.sync()
        let state = await phone.state()
        #expect(state.photos.first { $0.id == old }?.onDevice == [.thumb, .preview])
        #expect(state.photos.first { $0.id == new }?.onDevice == .all)
    }

    @Test func aMacWithoutRoomSaysSo() async throws {
        let world = try World(), mac = try await world.first(), disk = Disk(1005)
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let small = try await join(world, "Small Mac", .mac, disk: disk, to: mac)
        try await world.settle(mac, small)
        var state = await small.state()
        #expect(state.photos.first?.onDevice == .thumb && state.sync.storage.missing > 0 && state.sync.storage.keepsOriginals)
        disk.free = 10_000
        try await small.sync()
        state = await small.state()
        #expect(state.photos.first?.onDevice == .all && state.sync.storage.missing == 0)
    }

    @Test func remembersWhatToKeep() async throws {
        let world = try World(), mac = try await world.first()
        _ = try await mac.add(world.file("a.jpg", "photo a"))
        try await mac.sync()
        let secrets = MemorySecrets(), configuration = world.configuration("Phone", .phone, secrets: secrets)
        let phone = try await world.join(SyncedLibraryOpener(configuration), "Phone", to: mac)
        try await world.settle(mac, phone)
        #expect(await phone.state().photos.first?.onDevice == [.thumb, .preview])
        try await phone.setKeepsOriginals(true)
        try await phone.sync()
        #expect(await phone.state().photos.first?.onDevice == .all)
        await phone.close()
        let again = try #require(try await SyncedLibraryOpener(configuration).open() as? SyncedLibrary)
        #expect(await again.state().sync.storage.keepsOriginals)
    }
}
