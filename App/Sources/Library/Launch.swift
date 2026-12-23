import Foundation

/// Launch arguments that open a screen right away, for trying the app out and
/// for screenshots:
/// - `-show photos`: a section, by its name in `LibraryView.Section`.
/// - `-open photo:lake`: a photo, an album, a person, or a review by its ID.
/// - `-edit YES`: the photo's editor.
@MainActor
enum Launch {
    static var section: LibraryView.Section? {
        switch text("show") {
        case "albums": .albums
        case "photos": .photos
        case "people": .people
        case "reviews": .reviews
        default: nil
        }
    }

    static var route: Route? {
        guard let id = text("open") else { return nil }
        if id.hasPrefix("photo:") { return .photo(id, .all) }
        if id.hasPrefix("album:") { return .album(id) }
        if id.hasPrefix("person:") { return .person(id) }
        if id.hasPrefix("review-") { return .review(id) }
        return id == "reviews" ? .reviews : id == "sync" ? .sync : nil
    }

    static var edits: Bool { UserDefaults.standard.bool(forKey: "edit") }

    private static func text(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }
}
