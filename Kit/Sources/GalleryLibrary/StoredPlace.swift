import Automerge
import GalleryModel

/// Where a photo was taken, from two fields of its document:
/// - `place`: from its file or the app it came from, or what the person said.
/// - `placeMark`: `Mark.me` when the person said it, and `Mark.no` when they
///   took it away.
///
/// A document can have a `foundPlace` too, which the app once filled in without
/// asking. Nothing reads it: a place counts once the person confirms it.
struct StoredPlace {
    static let field = "place", mark = "placeMark"

    var place: Place?
    var origin: PlaceOrigin

    init(_ fields: Fields) {
        let mark = fields.string(Self.mark)
        if let place = fields.string(Self.field).flatMap({ Place(text: $0) }) {
            (self.place, origin) = (place, mark == nil ? .file : .person)
        } else {
            origin = mark == Mark.no ? .removed : .file
        }
    }

    /// The person says where it was, or takes the place away for nil.
    static func set(_ place: Place?, in document: Document) throws {
        try document.set(field, place?.text)
        try document.put(mark, place == nil ? Mark.no : Mark.me)
    }

    /// The app that the photo came from has another one now. Nil also undoes what
    /// the person said about a photo that had none.
    static func take(_ text: String?, in document: Document) throws {
        try document.set(field, text)
        try document.set(mark, nil)
    }
}
