import Foundation
import GalleryModel
import SyncKit
import SyncKitUI
import Testing
@testable import GalleryLibrary

/// A store that answers slowly, and where only some files have arrived, as
/// while another device uploads a large library.
private final class SlowStore: ObjectStore, @unchecked Sendable {
    private let base: any ObjectStore
    private let lock = NSLock()
    private var files: Set<String> = [], failed = 0
    init(_ base: any ObjectStore) { self.base = base }

    /// The files that count as uploaded, by their names in the store.
    var uploaded: Set<String> {
        get { lock.withLock { files } }
        set { lock.withLock { files = newValue } }
    }
    /// How often someone asked for a file that isn't there.
    var misses: Int { lock.withLock { failed } }

    private func isHere(_ name: String) -> Bool { !name.hasPrefix("blob/") || uploaded.contains(name) }

    func list(_ prefix: String) async throws -> [String] { try await base.list(prefix).filter(isHere) }
    func get(_ name: String) async throws -> Data {
        if name.hasPrefix("blob/") { try await Task.sleep(for: .milliseconds(20)) }
        guard isHere(name) else {
            lock.withLock { failed += 1 }
            throw ObjectStoreError.notFound(name)
        }
        return try await base.get(name)
    }
    func create(_ name: String, _ data: Data) async throws { try await base.create(name, data) }
    func delete(_ name: String) async throws { try await base.delete(name) }
}

/// What a new phone gets while the Mac uploads.
@Suite struct ArrivingTests {
    /// Each file that goes up wakes the phone, which syncs then. It must not
    /// spend its time on newer photos that aren't there yet.
    @Test func thumbnailsArriveWhileNewerOnesAreMissing() async throws {
        let world = try World(), mac = try await world.first(), count = 200
        func add(_ numbers: Range<Int>) async throws -> [GalleryModel.EntityID] {
            try await mac.add(contentsOf: numbers.map { try world.file("\($0).jpg", "photo \($0)") }).added
        }
        // The files of old photos have gone up, and those of newer ones not.
        let old = try await Set(add(0..<30))
        for photo in old { try await mac.perform(.setTaken(photo, CaptureDate(text: "2020-07-01T12:00:00+02:00"))) }
        try await mac.sync()
        let uploaded = try world.objects()
        _ = try await add(30..<count)
        try await mac.syncDocuments()

        var configuration = world.configuration("Phone", .phone)
        let store = SlowStore(configuration.store)
        configuration.store = store
        store.uploaded = uploaded
        let phone = try await world.join(configuration, to: mac), sync = LibrarySync(phone)
        for _ in 0..<10 {
            _ = try await sync.sync()
            try await Task.sleep(for: .milliseconds(100))
        }
        let here = await Set(phone.state().photos.filter { $0.onDevice.contains(.thumb) }.map(\.id))
        #expect(here == old)
        #expect(store.misses == 0)
        try await phone.transferFiles()
        #expect(await sync.transfers().download == SyncProgress(done: 30, total: count, unit: "thumbnails"))

        // The rest follows, and nothing is left to say.
        try await mac.sync()
        store.uploaded = try world.objects()
        try await phone.sync()
        #expect(await phone.state().photos.allSatisfy { $0.onDevice == [.thumb, .preview] })
        #expect(await sync.transfers().download == nil)
    }
}
