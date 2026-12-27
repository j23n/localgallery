import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import SyncKitUI
import Testing

/// Secrets in memory, as the Keychain holds them in the app.
final class MemorySecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    func read(_ name: String) throws -> Data? { lock.withLock { values[name] } }
    func write(_ name: String, _ data: Data) throws { lock.withLock { values[name] = data } }
    func remove(_ name: String) throws { lock.withLock { values[name] = nil } }
}

/// Files in these tests are text: anything that starts with `photo` counts as
/// a photo. Its pictures say what they were made from.
struct TextReader: MediaReader {
    func read(_ file: URL) async throws -> MediaFacts {
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        guard text.hasPrefix("photo") else { throw LibraryError.failed("It isn’t a photo.") }
        return MediaFacts(type: "image/jpeg", width: 40, height: 30, camera: "Test", taken: CaptureDate(text: "2026-07-01T12:00:00+02:00"),
                          thumb: Data("thumb of \(text)".utf8), preview: Data("preview of \(text)".utf8))
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_798_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: Double) { lock.withLock { current += seconds } }
}

/// Devices that share a folder on the disk. They sync only when a test says so.
final class World {
    let folder: URL
    let clock = TestClock()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Settings that no other test sees.
    func defaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: "kit-" + UUID().uuidString)) }

    @discardableResult
    func file(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent("files/" + name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func configuration(_ name: String, _ kind: Device.Kind = .mac, secrets: MemorySecrets = MemorySecrets()) -> LibraryConfiguration {
        var result = LibraryConfiguration(
            folder: folder.appendingPathComponent(name), store: FolderObjectStore(folder: folder.appendingPathComponent("store")), secrets: secrets,
            deviceName: name, deviceKind: kind, reader: TextReader(),
            renderer: { base, steps, side in Data("\(String(decoding: base, as: UTF8.self)) \(try steps.encoded()) \(side)".utf8) })
        // The Secure Enclave can stop answering when many tests ask it at once.
        result.usesEnclave = false
        result.now = { [clock] in clock.now }
        result.freeSpace = { _ in nil }
        return result
    }

    /// A library that syncs.
    func first(_ name: String = "Mac", code: RecoveryCode = RecoveryCode()) async throws -> SyncedLibrary {
        try await start(configuration(name), code: code)
    }

    func start(_ configuration: LibraryConfiguration, code: RecoveryCode = RecoveryCode()) async throws -> SyncedLibrary {
        let library = try await SyncedLibraryOpener(configuration).open()
        try await LibrarySync(library).start(savedCode: code, besidesOthers: false)
        return library
    }

    func open(_ name: String, _ kind: Device.Kind = .phone) async throws -> SyncedLibrary {
        try await SyncedLibraryOpener(configuration(name, kind)).open()
    }

    func join(_ name: String, _ kind: Device.Kind = .phone, to other: SyncedLibrary) async throws -> SyncedLibrary {
        try await join(configuration(name, kind), to: other)
    }

    func join(_ configuration: LibraryConfiguration, to other: SyncedLibrary) async throws -> SyncedLibrary {
        try await join(SyncedLibraryOpener(configuration).open(), to: other)
    }

    /// Adds a device to another one's library, as the shared screens do.
    /// - Parameter keeping: whether what it has goes along.
    @discardableResult
    func join(_ library: SyncedLibrary, to other: SyncedLibrary, keeping: Bool = true) async throws -> SyncedLibrary {
        let new = LibrarySync(library), old = LibrarySync(other), code = PairingCode(app: await old.appID), offeredAt = await other.configuration.now()
        if await new.phase == .on { try await new.fetchEverything() }
        try await new.requestToJoin(with: code, keepingEdits: keeping)
        #expect(try await old.joinRequest(for: code, offeredAt: offeredAt) == nil)
        let step = try await new.continueJoining(with: code)
        let request = try #require(try await old.joinRequest(for: code, offeredAt: offeredAt))
        #expect(step == .confirm(request.confirmation))
        try await old.approve(request, for: code, offeredAt: offeredAt)
        try await other.sync()
        try await new.confirmJoining(with: code)
        for _ in 0..<5 { if try await new.continueJoining(with: code) == .joined { break } }
        try await new.reload()
        // It can edit once it has read what the library had when it came.
        for _ in 0..<5 where await new.phase != .on { _ = try await library.syncDocuments() }
        #expect(await new.phase == .on)
        return library
    }

    private var store: URL { folder.appendingPathComponent("store") }

    func objects() throws -> Set<String> {
        // Paths from the store on: on a Mac, the temporary folder is behind a link.
        let files = FileManager.default.enumerator(atPath: store.path)
        var result: Set<String> = []
        while let name = files?.nextObject() as? String {
            if files?.fileAttributes?[.type] as? FileAttributeType == .typeRegular { result.insert(name) }
        }
        return result
    }

    func object(_ name: String) -> URL { store.appendingPathComponent(name) }

    /// Does two things at once: the second doesn't see what the first put
    /// into the store.
    func atOnce(_ first: () async throws -> Void, _ second: () async throws -> Void) async throws {
        let before = try objects()
        try await first()
        let new = try objects().subtracting(before), away = folder.appendingPathComponent("away-" + UUID().uuidString)
        func move(_ from: URL, _ to: URL) throws {
            for name in new {
                let target = to.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: from.appendingPathComponent(name), to: target)
            }
        }
        try move(store, away)
        try await second()
        try move(away, store)
    }

    /// Syncs until everything has gone around.
    func settle(_ libraries: SyncedLibrary...) async throws { for _ in 0..<3 { for library in libraries { try await library.sync() } } }
}

extension SyncedLibrary {
    func id(of name: String) async throws -> String { try #require(await engine.devices().first { $0.name == name }).id }
    /// Syncs, and waits for the files.
    func sync() async throws {
        try await syncDocuments()
        try await transferFiles()
    }
    /// Asks the catalog, which stays with its library.
    func look<Result: Sendable>(_ look: @Sendable (Catalog) -> Result) -> Result { look(catalog) }

    func state() async -> LibraryState { broadcast.current ?? LibraryState() }
    /// Adds files, and waits until the library has looked at them.
    func add(_ urls: URL...) async throws -> ImportProgress { try await add(contentsOf: urls) }
    func add(contentsOf urls: [URL]) async throws -> ImportProgress {
        var last = ImportProgress(done: 0, total: 0)
        for try await progress in importFiles(urls) { last = progress }
        await looking.finish()
        return last
    }
    func text(_ photo: String, _ edit: EditID? = nil, _ size: PictureSize = .thumb) async throws -> String {
        String(decoding: try await picture(of: photo, edit: edit, size: size), as: UTF8.self)
    }
    func liveText(_ photo: String) async throws -> String {
        let video = try await liveVideo(of: photo)
        let text = String(decoding: try Data(contentsOf: video), as: UTF8.self)
        await release(video)
        return text
    }
}
