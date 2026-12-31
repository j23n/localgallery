import Automerge
import GalleryModel

/// Where a photo was taken, from three fields of its document:
/// - `place`: from its file or the app it came from, or what the person said.
/// - `placeMark`: `Mark.me` when the person said it, and `Mark.no` when they
///   took it away.
/// - `foundPlace`: what the app found. It has a field of its own, so that it
///   never competes with the person's.
struct StoredPlace {
    static let field = "place", mark = "placeMark", found = "foundPlace"

    var place: Place?
    var origin: PlaceOrigin

    init(_ fields: Fields) {
        let mark = fields.string(Self.mark)
        if let place = fields.string(Self.field).flatMap({ Place(text: $0) }) {
            (self.place, origin) = (place, mark == nil ? .file : .person)
        } else if mark == Mark.no {
            origin = .removed
        } else {
            place = fields.string(Self.found).flatMap { Place(text: $0) }
            origin = place == nil ? .file : .nearby
        }
    }

    /// The person says where it was, or takes the place away for nil.
    static func set(_ place: Place?, in document: Document) throws {
        try document.set(field, place?.text)
        try document.put(mark, place == nil ? Mark.no : Mark.me)
    }

    /// The app found it. That counts only as long as nobody knows better.
    static func find(_ place: Place, in document: Document) throws {
        guard document.string(field) == nil, document.string(mark) != Mark.no else { return }
        try document.set(found, place.text)
    }

    /// The app that the photo came from has another one now.
    static func take(_ text: String?, in document: Document) throws {
        try document.set(field, text)
        try document.set(mark, nil)
    }
}
