import Foundation
import GallerySealed
import GalleryWidgets

/// Where the app leaves the files for its widgets. The app and the widgets
/// both have this file.
struct WidgetPlace: Sendable {
    let folder: URL
    let key: SealedKey

    static let current = ExtensionPlace.named("Widgets").map { WidgetPlace(folder: $0.folder, key: $0.key) }

    /// For a widget: the store, once the app has made its key.
    func store() throws -> WidgetStore? { try key.read().map { WidgetStore(folder: folder, key: $0) } }

    /// For the app.
    func storeOrMake() throws -> WidgetStore { WidgetStore(folder: folder, key: try key.readOrMake()) }

    /// What a widget can show now.
    static func content() -> WidgetContent? { (try? current?.store())?.content() }
}
