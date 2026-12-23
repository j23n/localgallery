import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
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
        // The loop syncs once at the start and then waits.
        result.syncInterval = .seconds(3600)
        result.pollInterval = .milliseconds(10)
        result.now = { [clock] in clock.now }
        result.freeSpace = { _ in nil }
        return result
    }

    func first(_ name: String = "Mac") async throws -> SyncedLibrary {
        let opener = SyncedLibraryOpener(configuration(name))
        #expect(try await opener.open() == nil)
        return try await opener.startEmpty(savedCode: opener.newRecoveryCode()) as! SyncedLibrary
    }

    func join(_ name: String, _ kind: Device.Kind = .phone, to other: SyncedLibrary) async throws -> SyncedLibrary {
        try await join(SyncedLibraryOpener(configuration(name, kind)), name, to: other)
    }

    func join(_ opener: SyncedLibraryOpener, _ name: String, to other: SyncedLibrary) async throws -> SyncedLibrary {
        let code = try await other.pairingCode()
        async let request = other.joinRequest()
        let number = try await opener.requestToJoin(code: code.text)
        #expect(try await request.number == number)
        #expect(try await request.device == name)
        async let library = opener.confirmJoin()
        try await other.approve(request)
        return try await library as! SyncedLibrary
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
    func notices() async -> [SyncNotice] { await state().sync.notices }
    func state() async -> LibraryState { broadcast.current ?? LibraryState() }
    func add(_ urls: URL...) async throws -> ImportProgress {
        var last = ImportProgress(done: 0, total: 0)
        for try await progress in importFiles(urls) { last = progress }
        return last
    }
    func text(_ photo: String, _ edit: EditID? = nil, _ size: PictureSize = .thumb) async throws -> String {
        String(decoding: try await picture(of: photo, edit: edit, size: size), as: UTF8.self)
    }
}
