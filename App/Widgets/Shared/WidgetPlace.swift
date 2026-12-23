import Foundation
import GalleryWidgets

/// Where the app leaves the files for its widgets. The app and the widgets
/// both have this file.
struct WidgetPlace: Sendable {
    let folder: URL
    let key: WidgetKey

    /// With a team, the container and the Keychain group that the app shares
    /// with its widgets. Without one there are none: the widgets of a test
    /// build read a folder next to the test store.
    static let current: WidgetPlace? = {
        if let group = setting("LocalGalleryAppGroup"), let keychain = setting("LocalGalleryKeychainGroup") {
            return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map {
                WidgetPlace(
                    folder: $0.appending(path: "Widgets", directoryHint: .isDirectory),
                    key: .keychain(group: keychain))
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
        let folder = URL(filePath: "/Users/Shared/LocalGallery Test/Widgets", directoryHint: .isDirectory)
            .appending(path: device, directoryHint: .isDirectory)
        return WidgetPlace(
            folder: folder.appending(path: "Content", directoryHint: .isDirectory),
            key: .file(folder.appending(path: "key")))
    }()

    /// Whether this build was signed without a team.
    static var isTest: Bool { setting("LocalGalleryAppGroup") == nil }

    private static func setting(_ name: String) -> String? {
        let value = Bundle.main.object(forInfoDictionaryKey: name) as? String
        return value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// For a widget: the store, once the app has made its key.
    func store() throws -> WidgetStore? { try key.read().map { WidgetStore(folder: folder, key: $0) } }

    /// For the app.
    func storeOrMake() throws -> WidgetStore { WidgetStore(folder: folder, key: try key.readOrMake()) }

    /// What a widget can show now.
    static func content() -> WidgetContent? { (try? current?.store())?.content() }
}
