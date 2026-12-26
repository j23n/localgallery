import Foundation
import GalleryModel
import SyncKit
import SyncKitUI

/// Sync for a ``SampleLibrary``. Its engine is real and its store is a
/// temporary folder, so every screen works, but no photo goes there and no
/// other device can join. A few made-up devices are in the list.
public actor SampleSync: SyncService {
    public nonisolated let engine: SyncEngine
    public nonisolated var cloud: CloudKitObjectStore? { nil }
    private let library: SampleLibrary
    private let folder: URL
    private var others: [SyncDevice]
    /// Whether another device changed the recovery code, and the person hasn't
    /// read that yet.
    private var hasNews: Bool
    private let uploadsLeft: Int

    #if os(iOS)
        static let name = "iPhone", kind = Device.Kind.phone
        private static let other = (name: "MacBook Air", kind: "mac")
        private static let kindName = "iphone"
    #else
        static let name = "MacBook Air", kind = Device.Kind.mac
        private static let other = (name: "iPhone", kind: "iphone")
        private static let kindName = "mac"
    #endif

    /// - Parameters:
    ///   - isOn: whether sync is on already.
    ///   - hasNews: whether there's something that the person has to know.
    ///   - uploadsLeft: how many files still go up. The number stays.
    public init(_ library: SampleLibrary, isOn: Bool, hasNews: Bool = false, uploadsLeft: Int = 0) async throws {
        self.library = library
        self.hasNews = hasNews
        self.uploadsLeft = uploadsLeft
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Sample-" + UUID().uuidString)
        let store = folder.appendingPathComponent("Store")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        engine = try SyncEngine(
            app: SyncApp(id: "org.example.gallery"), folder: folder.appendingPathComponent("Library"), store: FolderObjectStore(folder: store), secrets: SampleSecrets(), deviceName: Self.name,
            deviceKind: Self.kindName, usesEnclave: false)
        let now = Date()
        others = !isOn ? [] : [
            SyncDevice(
                id: "other", name: Self.other.name, kind: Self.other.kind, isThisDevice: false, addedAt: now.addingTimeInterval(-40 * 86_400),
                lastSynced: now.addingTimeInterval(-120)),
            SyncDevice(
                id: "pad", name: "iPad", kind: "ipad", isThisDevice: false, addedAt: now.addingTimeInterval(-12 * 86_400),
                lastSynced: now.addingTimeInterval(-86_400)),
        ]
        if isOn { try await engine.start(savedCode: RecoveryCode()) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    public func contents() async -> SyncContents? {
        guard let state = await library.updates().first(where: { _ in true }), !state.photos.isEmpty else { return nil }
        let albums = state.albums.count { $0.kind == .album }
        return SyncContents("\(state.photos.count) photos and \(albums) albums", bytes: state.sync.libraryBytes)
    }

    /// The photos aren't in the engine, so it can't tell their size.
    public func localSize() async -> LocalSize {
        let state = await library.updates().first { _ in true }
        return LocalSize(blobs: state?.sync.localBytes ?? 0, database: await engine.localSize().database)
    }

    /// There's nothing to work out again: the photos aren't in the engine.
    public func apply(_ report: SyncReport) async throws {}

    public func sync() async throws -> SyncReport {
        var report = try await engine.sync()
        try await handle(report)
        report.recoveryCodeChanged = hasNews
        return report
    }

    public func transfers() async -> SyncTransfers { SyncTransfers(uploadsLeft: uploadsLeft) }

    public func acknowledgeCodeChange() async throws { hasNews = false }

    public func devices() async -> [SyncDevice] { await engine.devices() + others }

    public func remove(_ device: String) async throws -> SyncReport {
        others.removeAll { $0.id == device }
        return try await sync()
    }
}

/// The keys of a sample last as long as it does.
private final class SampleSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    func read(_ name: String) throws -> Data? { lock.withLock { values[name] } }
    func write(_ name: String, _ data: Data) throws { lock.withLock { values[name] = data } }
    func remove(_ name: String) throws { lock.withLock { values[name] = nil } }
}
