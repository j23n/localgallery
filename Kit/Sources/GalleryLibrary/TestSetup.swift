import Foundation
import GalleryModel
import SyncKit

/// Keeps this device's keys in a readable file next to its library, so what's
/// in there isn't protected from others who use the Mac. Only for trying the
/// app out: a build without a team would have to ask for the Keychain's
/// password again after every change. The real app uses SyncKit's
/// `KeychainSecretStore`.
struct TestSecrets: SecretStore {
    let folder: URL

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-")) }

    func read(_ name: String) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file(name).path) else { return nil }
        return try Data(contentsOf: file(name))
    }

    func write(_ name: String, _ data: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file(name), options: .atomic)
    }

    func remove(_ name: String) throws { if try read(name) != nil { try FileManager.default.removeItem(at: file(name)) } }
}

/// The way to the folder where test devices meet. Turned off, this device is
/// offline, so that two devices can change the same photo without knowing of
/// each other.
public final class TestConnection: @unchecked Sendable {
    private let lock = NSLock()
    private var on = true

    public init() {}

    public var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

/// A store that can't be reached while its connection is off.
struct TestStore: ObjectStore {
    let base: any ObjectStore
    let connection: TestConnection

    static let offline = "This device is offline."

    private func reach() throws -> any ObjectStore {
        guard connection.isOn else { throw ObjectStoreError.unavailable(Self.offline) }
        return base
    }

    func list(_ prefix: String) async throws -> [String] { try await reach().list(prefix) }
    func get(_ name: String) async throws -> Data { try await reach().get(name) }
    func create(_ name: String, _ data: Data) async throws { try await reach().create(name, data) }
    func delete(_ name: String) async throws { try await reach().delete(name) }
    func isStored(_ name: String) async throws -> Bool { try await reach().isStored(name) }
}

/// Stands for iCloud in a build that can't use it.
struct NoStore: ObjectStore {
    private var refusal: ObjectStoreError { .unavailable("This copy of LocalGallery can’t use iCloud") }
    func list(_ prefix: String) async throws -> [String] { throw refusal }
    func get(_ name: String) async throws -> Data { throw refusal }
    func create(_ name: String, _ data: Data) async throws { throw refusal }
    func delete(_ name: String) async throws { throw refusal }
    func isStored(_ name: String) async throws -> Bool { throw refusal }
}

extension LibraryConfiguration {
    /// A library in a build without iCloud. It doesn't sync, or for trying that
    /// out, the devices meet in a folder.
    ///
    /// - Parameters:
    ///   - profile: names this device's own copy, so that two copies of the app
    ///     on one Mac are two devices.
    ///   - home: where the copies go, one folder for each profile.
    ///   - store: the folder where the devices meet, or nil for no sync.
    public static func test(profile: String, home: URL, store: URL?, connection: TestConnection = TestConnection(), deviceName: String,
                            deviceKind: Device.Kind, reader: any MediaReader, renderer: @escaping PictureRenderer,
                            tagger: (any PhotoTagger)? = nil, faceFinder: (any FaceFinder)? = nil) -> LibraryConfiguration {
        let folder = home.appendingPathComponent(profile.replacingOccurrences(of: "/", with: "-"))
        let place: any ObjectStore = store.map { TestStore(base: FolderObjectStore(folder: $0), connection: connection) } ?? NoStore()
        var result = LibraryConfiguration(
            folder: folder.appendingPathComponent("Library"), store: place,
            secrets: TestSecrets(folder: folder.appendingPathComponent("Keys")), deviceName: deviceName, deviceKind: deviceKind,
            reader: reader, renderer: renderer, tagger: tagger, faceFinder: faceFinder)
        result.usesEnclave = false
        result.hasStore = store != nil
        return result
    }
}
