import Foundation
import GalleryModel
import SyncKit

/// Keeps this device's keys in a readable file next to its library, so what's
/// in there isn't protected from others who use the Mac. Only for trying the
/// app out: a build without a team would have to ask for the Keychain's
/// password again after every change. The real app uses `KeychainSecrets`.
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

extension LibraryConfiguration {
    /// A library for trying the app out without iCloud. The devices meet in a
    /// folder.
    ///
    /// - Parameters:
    ///   - profile: names this device's own copy, so that two copies of the app
    ///     on one Mac are two devices.
    ///   - home: where the copies go, one folder for each profile.
    ///   - store: the folder where the devices meet.
    public static func test(profile: String, home: URL, store: URL, connection: TestConnection = TestConnection(), deviceName: String,
                            deviceKind: Device.Kind, reader: any MediaReader, renderer: @escaping PictureRenderer,
                            tagger: (any PhotoTagger)? = nil, faceFinder: (any FaceFinder)? = nil) -> LibraryConfiguration {
        let folder = home.appendingPathComponent(profile.replacingOccurrences(of: "/", with: "-"))
        var result = LibraryConfiguration(
            folder: folder.appendingPathComponent("Library"), store: TestStore(base: FolderObjectStore(folder: store), connection: connection),
            secrets: TestSecrets(folder: folder.appendingPathComponent("Keys")), deviceName: deviceName, deviceKind: deviceKind,
            reader: reader, renderer: renderer, tagger: tagger, faceFinder: faceFinder)
        result.usesEnclave = false
        return result
    }
}
