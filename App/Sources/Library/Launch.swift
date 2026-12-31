import Foundation
import GalleryModel

/// Launch arguments that open a screen right away, for trying the app out and
/// for screenshots:
/// - `-show photos`: a section, by its name in `LibraryView.Section`, or an
///   album or a folder by its ID. An iPhone shows all albums for those.
///   `search` is the start of a search, over the photos on iPad and Mac.
/// - `-open photo:lake`: a photo, an album, a person, or a review by its ID.
/// - `-open days/2026-10-09`: a memory by its ID, or all of them for `memories`.
/// - `-open people` or `albums`: all of them.
/// - `-open similar`: the groups of similar photos.
/// - `-open similar:photo:snow`: a group by its first photo.
/// - `-open missing`: the photos without a place, or `missing:photo:hamburg-0`
///   for a group by its first photo.
/// - `-open place:DE`: the photos of a country, `places` for all places, or
///   `map` for the map.
/// - `-play YES`: the memory's slideshow, or the open Live Photo's video.
/// - `-today 2027-10-10`: the memories of that day.
/// - `-edit YES`: the photo's editor.
/// - `-details YES`: the photo's details.
/// - `-add tag`: the question for a new tag in the details, or `person` for
///   someone who's on the photo. `place` picks one for a group of photos
///   without a place.
/// - `-faces YES`: the faces on the photo, to name them.
/// - `-who YES`: the first faces without a name, to say who it is.
/// - `-type lu`: a text in the field of such a question.
/// - `-contact link`: the contacts to link a person to, or `show` for the card
///   of the one they're linked to.
/// - `-people on`: links people to the made-up ones in the People app. `link`
///   opens those to link a person to.
/// - `-select YES`: an album with its first photos picked.
/// - `-share 20`: shares the open photo, or the picked ones, after as many
///   seconds each as if they had to be downloaded.
/// - `-search lake`: the search for a text. `-with person:ada`,
///   `-tagged Nature/Lake` and `-year 2026` narrow it down, also without a text.
/// - `-photoOrders {photos=size;}`: how screens are sorted, by their names in
///   `SortOrders`. `-similarOrder most` does it for the groups of similar photos.
/// - `-end YES`: the end of the settings.
/// - `-activity YES`: all that the app works on, or on a Mac one part of it by
///   its name in `Activity.Kind`, such as `faces`.
/// - `-activity faces -reset found`: the question before a reset, with a choice
///   by its name in `LookReset`.
/// - `-import look`: the import from Apple Photos, at a step by its name in
///   `PhotosImport.Step`.
/// - `-newPhotos YES`: copies new photos from Apple Photos, and offers to
///   delete them there.
/// - `-inFiles YES`: shows the photos in the Files app.
@MainActor
enum Launch {
    static var section: LibraryView.Section? {
        switch text("show") {
        case let id? where id.hasPrefix("album:"): LibraryView.hasSidebar ? .album(id) : .collections
        case "photos": .photos
        case "collections": .collections
        case "people": .people
        case "places": .places
        case "reviews": .reviews
        case "similar": .similar
        case "missing": .missingPlaces
        case "search": LibraryView.hasSidebar ? .photos : .search
        // An iPhone opens on Photos, but these screens belong to Collections.
        default: route == nil ? nil : .collections
        }
    }

    static var route: Route? {
        guard let id = text("open") else {
            // Without a sidebar, the albums are a page in Collections.
            return !LibraryView.hasSidebar && text("show")?.hasPrefix("album:") == true ? .albums : nil
        }
        if id.hasPrefix("photo:") { return .photo(id, .all) }
        if id.hasPrefix("album:") { return .album(id) }
        if id.hasPrefix("person:") { return .person(id) }
        if id.hasPrefix("review-") { return .review(id) }
        if id.hasPrefix("similar:") { return .similarGroup(String(id.dropFirst(8))) }
        if id.hasPrefix("missing:") { return .missingGroup(String(id.dropFirst(8))) }
        if id.hasPrefix("place:") { return .grid(.place(String(id.dropFirst(6)))) }
        if ["on/", "days/", "album/"].contains(where: id.hasPrefix) { return .memory(id) }
        return switch id {
        case "reviews": .reviews
        case "sync": .sync
        case "settings": .settings
        case "memories": .memories
        case "similar": .similar
        case "missing": .missingPlaces
        case "people": .people
        case "albums": .albums
        case "places": .places
        case "map": .photoMap(nil)
        default: nil
        }
    }

    static var edits: Bool { isOn("edit") }
    static var showsDetails: Bool { isOn("details") }
    static var addsTag: Bool { text("add") == "tag" }
    static var addsPlace: Bool { text("add") == "place" }
    static var addsPerson: Bool { text("add") == "person" }
    static var marksFaces: Bool { isOn("faces") }
    static var asksWho: Bool { isOn("who") }
    static var typed: String { text("type") ?? "" }
    static var linksContact: Bool { text("contact") == "link" }
    static var showsContact: Bool { text("contact") == "show" }
    static var usesPeople: Bool { ["on", "link"].contains(text("people")) }
    static var linksInPeople: Bool { text("people") == "link" }
    static var selects: Bool { isOn("select") }
    static var shareTakes: Int? { text("share").flatMap { Int($0) } }
    static var plays: Bool { isOn("play") }
    /// Noon of the day to show memories for, instead of today.
    static var today: Date? {
        let format = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        return text("today").flatMap { try? Date($0, strategy: format) }?.addingTimeInterval(12 * 3600)
    }
    static var search: PhotoSearch {
        PhotoSearch(
            text: text("search") ?? "", people: text("with").map { [$0] } ?? [], tags: text("tagged").map { [$0] } ?? [],
            dates: text("year").flatMap { Int($0) }.map { .year($0) })
    }
    static var startsSearch: Bool { text("show") == "search" }
    static var copiesNewPhotos: Bool { isOn("newPhotos") }
    static var showsInFiles: Bool { isOn("inFiles") }
    static var showsEnd: Bool { isOn("end") }
    static var showsActivity: Bool { isOn("activity") || activityTopic != nil }
    static var activityTopic: Activity.Kind? { text("activity").flatMap { Activity.Kind(rawValue: $0) } }
    static var reset: LookReset? { text("reset").flatMap { LookReset(rawValue: $0) } }

    static var importStep: PhotosImport.Step? { text("import").flatMap { PhotosImport.Step(rawValue: $0) } }

    private static func isOn(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: name) }

    private static func text(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }
}
