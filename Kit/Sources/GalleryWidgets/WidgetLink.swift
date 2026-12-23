import Foundation
import GalleryModel

/// Where a click on a widget leads in the app, as a URL.
public enum WidgetLink: Hashable, Sendable {
    case photos(of: WidgetChoice.ID, photo: EntityID? = nil)
    case memory(String)

    /// The app's Info.plist has it too.
    public static let scheme = "com.j23n.localgallery.next"

    public init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch url.host() {
        case "photos":
            guard let choice = value("of") else { return nil }
            self = .photos(of: choice, photo: value("photo"))
        case "memory":
            guard let id = value("id") else { return nil }
            self = .memory(id)
        default: return nil
        }
    }

    public var url: URL? {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        switch self {
        case .photos(let choice, let photo):
            parts.host = "photos"
            parts.queryItems = [URLQueryItem(name: "of", value: choice)]
            if let photo { parts.queryItems?.append(URLQueryItem(name: "photo", value: photo)) }
        case .memory(let id):
            parts.host = "memory"
            parts.queryItems = [URLQueryItem(name: "id", value: id)]
        }
        return parts.url
    }
}
