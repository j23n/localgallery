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

extension LibraryConfiguration {
    /// A library for trying the app out without iCloud. The devices meet in a
    /// folder.
    ///
    /// - Parameters:
    ///   - profile: names this device's own copy, so that two copies of the app
    ///     on one Mac are two devices.
    ///   - home: where the copies go, one folder for each profile.
    public static func test(profile: String, home: URL, store: URL, deviceName: String, deviceKind: Device.Kind, reader: any MediaReader,
                            renderer: @escaping PictureRenderer) -> LibraryConfiguration {
        let folder = home.appendingPathComponent(profile.replacingOccurrences(of: "/", with: "-"))
        var result = LibraryConfiguration(
            folder: folder.appendingPathComponent("Library"), store: FolderObjectStore(folder: store),
            secrets: TestSecrets(folder: folder.appendingPathComponent("Keys")), deviceName: deviceName, deviceKind: deviceKind,
            reader: reader, renderer: renderer)
        result.usesEnclave = false
        return result
    }
}
