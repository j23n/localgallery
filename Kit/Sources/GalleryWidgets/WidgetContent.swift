import Foundation
import GalleryModel

/// What the widgets know of the library. The app writes it, because the
/// widgets can't open the library.
public struct WidgetContent: Codable, Hashable, Sendable {
    /// What a widget can show, in the order of the menu.
    public var choices: [WidgetChoice]
    /// The photos of the choices that are on a widget now.
    public var photos: [WidgetChoice.ID: [WidgetPhoto]]
    /// The memories of the next days, by `WidgetMemory.day`. Nil while no
    /// widget shows memories.
    public var memories: [String: [WidgetMemory]]?

    public init(
        choices: [WidgetChoice] = [], photos: [WidgetChoice.ID: [WidgetPhoto]] = [:],
        memories: [String: [WidgetMemory]]? = nil
    ) {
        self.choices = choices
        self.photos = photos
        self.memories = memories
    }

    /// The next photos for a widget, a new one each full hour. The first one
    /// is for `start` itself.
    /// - Parameter shift: how many photos ahead it is, so that widgets of
    ///   different sizes show different photos.
    public func hours(
        of choice: WidgetChoice.ID, from start: Date, count: Int, shift: Int = 0
    ) -> [(date: Date, photo: WidgetPhoto)] {
        guard let photos = photos[choice], !photos.isEmpty else { return [] }
        let first = Int((start.timeIntervalSinceReferenceDate / 3600).rounded(.down))
        // One photo stays, so there's nothing to come.
        return (0..<(photos.count == 1 ? 1 : max(1, count))).map { step in
            let hour = first + step
            let date = step == 0 ? start : Date(timeIntervalSinceReferenceDate: Double(hour) * 3600)
            return (date, photos[(((hour + shift) % photos.count) + photos.count) % photos.count])
        }
    }
}

/// Which photos a widget shows.
public struct WidgetChoice: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case all, favorites, album, person, tag }

    /// `all`, `favorites`, an album's or a person's ID, or `tag:` and the tag.
    public let id: String
    public var name: String
    /// The folders that an album is in, or the tags above a tag.
    public var path: String?

    public init(id: String, name: String, path: String? = nil) {
        self.id = id
        self.name = name
        self.path = path
    }

    public static let all = WidgetChoice(id: "all", name: "All Photos")
    public static let favorites = WidgetChoice(id: "favorites", name: "Favorites")

    public var kind: Kind { Self.kind(of: id) }

    public static func kind(of id: ID) -> Kind {
        if id == favorites.id { return .favorites }
        if id.hasPrefix("album:") { return .album }
        if id.hasPrefix("person:") { return .person }
        return id.hasPrefix(tagPrefix) ? .tag : .all
    }

    private static let tagPrefix = "tag:"
    static func tagID(_ tag: String) -> ID { tagPrefix + tag }

    /// The tag of a choice for one, such as `Nature/Lake`.
    public static func tag(of id: ID) -> String? {
        id.hasPrefix(tagPrefix) ? String(id.dropFirst(tagPrefix.count)) : nil
    }
}

/// A photo that a widget can show.
public struct WidgetPhoto: Codable, Hashable, Sendable {
    public var id: EntityID
    /// The name of its picture in the `WidgetStore`.
    public var picture: String
    public var taken: CaptureDate?

    public init(id: EntityID, picture: String, taken: CaptureDate? = nil) {
        self.id = id
        self.picture = picture
        self.taken = taken
    }
}
