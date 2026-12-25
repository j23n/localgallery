import Foundation
import GallerySealed

/// Where the app leaves files for one of its extensions. The app and its
/// extensions all have this file.
struct ExtensionPlace: Sendable {
    let folder: URL
    let key: SealedKey

    /// With a team, the container and the Keychain group that the app shares
    /// with its extensions. Without one there are none: the extensions of a test
    /// build read a folder next to the test store.
    /// - Parameter name: `Widgets` or `Files`.
    static func named(_ name: String) -> ExtensionPlace? {
        if let group = setting("LocalGalleryAppGroup"), let keychain = setting("LocalGalleryKeychainGroup") {
            return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map {
                ExtensionPlace(
                    folder: $0.appending(path: name, directoryHint: .isDirectory),
                    key: .keychain(group: keychain, service: name.lowercased()))
            }
        }
        #if os(macOS)
            let device: String? = "Mac"
        #elseif targetEnvironment(simulator)
            let device = ProcessInfo.processInfo.environment["SIMULATOR_UDID"]
        #else
            let device: String? = nil
        #endif
        guard let device else { return nil }
        let folder = URL(filePath: "/Users/Shared/LocalGallery Test", directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .isDirectory)
            .appending(path: device, directoryHint: .isDirectory)
        return ExtensionPlace(
            folder: folder.appending(path: "Content", directoryHint: .isDirectory),
            key: .file(folder.appending(path: "key")))
    }

    /// Whether this build was signed without a team.
    static var isTest: Bool { setting("LocalGalleryAppGroup") == nil }

    private static func setting(_ name: String) -> String? {
        let value = Bundle.main.object(forInfoDictionaryKey: name) as? String
        return value.flatMap { $0.isEmpty ? nil : $0 }
    }
}
