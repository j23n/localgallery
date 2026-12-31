import Automerge
import Foundation
import GalleryModel
import SyncKit

/// What another app had for a photo when it was imported last, in the photo's
/// field `source.<its ID there>`. What's still the same here changes along with
/// the other app. What the person changed here stays.
struct StoredSource: StoredText, Hashable, Sendable {
    static let prefix = "source."

    /// The date with its offset, or in UTC when the other app has no time zone.
    var taken: String?
    var isLocal: Bool
    var place: String?
    var caption: String?
    var tags: [String]
    var isFavorite: Bool
    var isHidden: Bool
    var isPick: Bool
    /// The edit that was imported, and when it was made.
    var edit: EditID?
    var edited: String?
    /// The albums that the photo was put in, by their IDs in the other app.
    var albums: [String] = []

    init(_ photo: OutsidePhoto) {
        taken = photo.taken.map { CaptureDate(date: $0, offset: photo.offset ?? 0).text }
        isLocal = photo.offset != nil
        place = photo.place?.text
        caption = photo.caption.flatMap { $0.isEmpty ? nil : $0 }
        tags = Set(photo.tags.filter { !$0.isEmpty }).sorted()
        isFavorite = photo.isFavorite
        isHidden = photo.isHidden
        isPick = photo.isPick
        edited = photo.isEdited ? photo.edited.map(Stamp.text) : nil
    }

    static func all(in document: Document) -> [String: StoredSource] { all(in: Fields(document)) }

    static func all(in fields: Fields) -> [String: StoredSource] {
        var result: [String: StoredSource] = [:]
        for key in fields.keys where key.hasPrefix(prefix) {
            if let source = fields.string(key).flatMap({ StoredSource(text: $0) }) { result[String(key.dropFirst(prefix.count))] = source }
        }
        return result
    }

    func write(to document: Document, as id: String) throws { try document.put(Self.prefix + id, text()) }

    /// Puts what the other app has into a photo's document, except for the
    /// edit and the albums.
    ///
    /// - Parameters:
    ///   - old: what it had the last time; nil when it wasn't imported before.
    ///   - offset: for a date without a time zone.
    /// - Returns: whether something is different here and stays.
    func merge(into document: Document, old: StoredSource?, offset: Int) throws -> Bool {
        var isKept = false
        func take<Value: Equatable>(_ now: Value?, _ before: Value?, _ here: Value?, isSame: (Value, Value) -> Bool = { $0 == $1 }, write: (Value?) throws -> Void) rethrows {
            func same(_ a: Value?, _ b: Value?) -> Bool {
                guard let a, let b else { return a == nil && b == nil }
                return isSame(a, b)
            }
            // Nothing changed there, or it's the same here already.
            if old != nil, now == before { return }
            if same(now, here) { return }
            // Untouched here, or never set.
            if old == nil ? here == nil : same(before, here) { try write(now) } else if old != nil || now != nil { isKept = true }
        }

        let here = document.string("taken")
        // Without a time zone, only the moment counts.
        func date(_ text: String) -> Date? { CaptureDate(text: text)?.date }
        try take(taken, old?.taken, here, isSame: { date($0) == date($1) }) { value in
            guard let value, let date = date(value) else { return try document.set("taken", nil) }
            let own = isLocal ? CaptureDate(text: value)?.offset : here.flatMap { CaptureDate(text: $0)?.offset }
            try document.put("taken", CaptureDate(date: date, offset: own ?? offset).text)
        }
        try take(place, old?.place, document.string("place")) { try StoredPlace.take($0, in: document) }
        try take(caption, old?.caption, document.string("caption")) { try document.set("caption", $0) }

        func flag(_ key: String, _ now: Bool, _ before: Bool?, standard: Bool = false) throws {
            let here = document.flag(key)
            if old != nil, now == before { return }
            if (here ?? standard) == now { return }
            if here == nil || (old != nil && here == before) { try document.put(key, now) } else { isKept = true }
        }
        try flag("favorite", isFavorite, old?.isFavorite)
        try flag("hidden", isHidden, old?.isHidden)
        try flag("pick", isPick, old?.isPick, standard: true)

        let before = Set(old?.tags ?? [])
        guard let map = document.map("tags") else { return isKept }
        for tag in Set(tags).subtracting(before) {
            // The person took it off here.
            if document.string(tag, in: map) == Mark.no { isKept = true } else { try document.put(tag, in: "tags", Mark.me) }
        }
        for tag in before.subtracting(tags) where document.string(tag, in: map) == Mark.me { try document.put(tag, in: "tags", nil) }
        return isKept
    }
}

/// What another app had for an album or a folder, in its field `source`.
struct StoredAlbumSource: StoredText, Hashable, Sendable {
    var name: String
    var order: String
    /// The folder's ID here.
    var parent: String?
}
