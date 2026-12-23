import Foundation
import GalleryModel

/// Where a click on a widget leads in the app, as a URL.
public struct WidgetLink: Hashable, Sendable {
    /// The app's Info.plist has it too.
    public static let scheme = "com.j23n.localgallery.next"

    public var choice: WidgetChoice.ID
    public var photo: EntityID?

    public init(choice: WidgetChoice.ID, photo: EntityID? = nil) {
        self.choice = choice
        self.photo = photo
    }

    public init?(_ url: URL) {
        guard url.scheme == Self.scheme, url.host() == "photos",
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let choice = items.first(where: { $0.name == "of" })?.value
        else { return nil }
        self.init(choice: choice, photo: items.first { $0.name == "photo" }?.value)
    }

    public var url: URL? {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = "photos"
        parts.queryItems = [URLQueryItem(name: "of", value: choice)]
        if let photo { parts.queryItems?.append(URLQueryItem(name: "photo", value: photo)) }
        return parts.url
    }
}
