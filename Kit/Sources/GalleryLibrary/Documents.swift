import Automerge
import Crypto
import Foundation
import GalleryModel
import SyncKit

/// An entity's ID in SyncKit. The screens use its text.
typealias DocumentID = SyncKit.EntityID

/// How the library's documents are laid out: the entity kinds, their fields,
/// and the containers that every copy of a document starts with.
enum Layout {
    static let photo = "photo", album = "album", person = "person", library = "library"
    /// What the faces on one photo look like. Apart from the photo, because
    /// only a whole document can be erased for good.
    static let prints = "prints"
    /// What the app's models saw on one photo, apart from it for the same reason.
    static let clues = "clues"

    static let app = SyncApp(id: "com.j23n.localgallery") { id in genesis(id.kind) }

    static func genesis(_ kind: String) -> Genesis? {
        switch kind {
        case photo: maps("photo/1", ["edits", "faces", "people", "tags"])
        case album: maps("album/1", ["photos"])
        case library: maps("library/1", ["apart", "hiddenMemories"])
        default: nil
        }
    }

    private static func maps(_ name: String, _ keys: [String]) -> Genesis {
        Genesis(name) { document in for key in keys { _ = try document.putObject(obj: .ROOT, key: key, ty: .Map) } }
    }

    /// The document for what belongs to the whole library.
    static let main = DocumentID("library:main")

    /// The name of the photo made from a file: a UUID made from its content, so
    /// that two devices that import the same file edit one document.
    ///
    /// - Parameter variant: set for another photo with the same original, such
    ///   as one that shows another edit.
    static func photoID(hash: String, variant: String = "") -> DocumentID? { DocumentID(kind: photo, name: uuid("photo/1/\(hash)/\(variant)")) }

    /// The name of an album or a folder that comes from another app, by its ID
    /// there. One that was deleted here stays away, because its ID is used up.
    static func albumID(outside id: String) -> DocumentID? { DocumentID(kind: album, name: uuid("album/1/\(id)")) }

    /// The ID of an edit from another app, by the hash of the file that says
    /// how it was made.
    static func editID(recipe hash: String) -> EditID { uuid("edit/1/\(hash)") }

    private static func uuid(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        var bytes = Array(digest.prefix(16))
        // Version 8 is for UUIDs that an app makes its own way.
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }.uuidString.lowercased()
    }
}

extension Document {
    func string(_ key: String, in object: ObjId = .ROOT) -> String? {
        guard case .Scalar(.String(let text))? = try? get(obj: object, key: key) else { return nil }
        return text
    }

    /// Every value of a field that devices set at the same time, in a fixed
    /// order. One, when they agree.
    func strings(_ key: String, in object: ObjId = .ROOT) -> [String] {
        ((try? getAll(obj: object, key: key)) ?? []).compactMap {
            if case .Scalar(.String(let text)) = $0 { text } else { nil }
        }.sorted()
    }

    func number(_ key: String) -> Double? {
        switch try? get(obj: .ROOT, key: key) {
        case .Scalar(.Int(let value))?: Double(value)
        case .Scalar(.Uint(let value))?: Double(value)
        case .Scalar(.F64(let value))?: value
        default: nil
        }
    }

    func flag(_ key: String) -> Bool? {
        guard case .Scalar(.Boolean(let value))? = try? get(obj: .ROOT, key: key) else { return nil }
        return value
    }

    /// A map from the document's genesis.
    func map(_ key: String) -> ObjId? {
        guard case .Object(let id, .Map)? = try? get(obj: .ROOT, key: key) else { return nil }
        return id
    }

    func put(_ key: String, _ value: String) throws { try put(obj: .ROOT, key: key, value: .String(value)) }
    func put(_ key: String, _ value: Bool) throws { try put(obj: .ROOT, key: key, value: .Boolean(value)) }

    /// Sets a field, or removes it for nil.
    func set(_ key: String, _ value: String?) throws {
        if let value { try put(key, value) } else if try get(obj: .ROOT, key: key) != nil { try delete(obj: .ROOT, key: key) }
    }

    func put(_ key: String, in map: String, _ value: String?) throws {
        guard let object = self.map(map) else { throw LibraryError.failed("This photo’s data is damaged.") }
        if let value { try put(obj: object, key: key, value: .String(value)) } else if try get(obj: object, key: key) != nil {
            try delete(obj: object, key: key)
        }
    }
}

/// Everything in a document, or in a map in it, read in one step. That's much
/// faster than to ask for one field after the other.
struct Fields {
    private let document: Document
    private let object: ObjId
    private let values: [String: Value]

    /// - Parameter object: nil for a map that isn't there.
    init(_ document: Document, _ object: ObjId? = .ROOT) {
        self.document = document
        self.object = object ?? .ROOT
        let entries = object.flatMap { try? document.mapEntries(obj: $0) } ?? []
        values = Dictionary(entries, uniquingKeysWith: { first, _ in first })
    }

    var keys: some Collection<String> { values.keys }

    func string(_ key: String) -> String? {
        guard case .Scalar(.String(let text))? = values[key] else { return nil }
        return text
    }

    /// Every value that devices set at the same time (`Document.strings`).
    func strings(_ key: String) -> [String] { values[key] == nil ? [] : document.strings(key, in: object) }

    func number(_ key: String) -> Double? {
        switch values[key] {
        case .Scalar(.Int(let value))?: Double(value)
        case .Scalar(.Uint(let value))?: Double(value)
        case .Scalar(.F64(let value))?: value
        default: nil
        }
    }

    func flag(_ key: String) -> Bool? {
        guard case .Scalar(.Boolean(let value))? = values[key] else { return nil }
        return value
    }

    /// What's in a map in the document.
    func map(_ key: String) -> Fields {
        guard case .Object(let id, .Map)? = values[key] else { return Fields(document, nil) }
        return Fields(document, id)
    }
}

// MARK: Values

/// Dates in documents, in UTC to the second.
enum Stamp {
    static func text(_ date: Date) -> String { date.formatted(.iso8601) }
    static func date(_ text: String) -> Date? { try? Date(text, strategy: .iso8601) }
}

/// A date with its offset, such as `2026-12-22T21:04:00+01:00`.
extension CaptureDate {
    var text: String {
        let local = Stamp.text(date.addingTimeInterval(Double(offset))).dropLast()
        let minutes = abs(offset) / 60
        func pad(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return local + (offset < 0 ? "-" : "+") + pad(minutes / 60) + ":" + pad(minutes % 60)
    }

    init?(text: String) {
        guard text.count > 6, let date = Stamp.date(text.dropLast(6) + "Z") else { return nil }
        let zone = text.suffix(6), parts = zone.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, zone.first == "+" || zone.first == "-" else { return nil }
        let offset = (parts[0] * 60 + parts[1]) * (zone.first == "-" ? -60 : 60)
        self.init(date: date.addingTimeInterval(-Double(offset)), offset: offset)
    }
}

/// Both numbers in one text, so that two devices can't mix halves of two places.
extension Place {
    var text: String {
        func round(_ value: Double) -> Double { (value * 1_000_000).rounded() / 1_000_000 }
        return "\(round(latitude)),\(round(longitude))"
    }

    init?(text: String) {
        let parts = text.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, abs(parts[0]) <= 90, abs(parts[1]) <= 180 else { return nil }
        self.init(latitude: parts[0], longitude: parts[1])
    }
}

/// Small texts in documents that hold several values. Every device writes the
/// same values the same way.
protocol StoredText: Codable {}

extension StoredText {
    func text() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    init?(text: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)) else { return nil }
        self = value
    }
}

/// An entry in a photo's `edits`. It never changes once it's written.
struct StoredEdit: StoredText {
    static let original = "original"

    var at: String
    /// The ID of the device that made it.
    var device: String
    /// The edit that was shown before.
    var from: [String]
    /// `original`, or the edit whose finished picture the steps start from.
    var base: String
    var steps: EditSteps?
    /// The extension of a finished picture's file, such as `heic`.
    var file: String?
}

/// Says in `trashed` that a photo is in Recently Deleted.
struct StoredTrash: StoredText {
    var at: String
    var device: String
    /// The values of `touched` that the person saw. When another device made a
    /// change they didn't see, the photo comes back.
    var seen: [String]
}

/// Says in `restored` that the person took a photo out of Recently Deleted.
struct StoredRestore: StoredText, Hashable {
    var at: String
    var device: String
    /// The erasure they knew of. When another device erased the photo without
    /// knowing that it was restored, someone has to say which counts.
    var erasure: String?

    static func erasure(_ revival: Revival) -> String { revival.deletedOn + " " + Stamp.text(revival.deletedAt) }
}

/// An entry in a photo's `people`. `PhotoPeople` says what its key means.
struct StoredPerson: StoredText, Hashable {
    var person: String
    var by: String
}

/// Says in a person's `contact` who they are in the address book.
struct StoredContact: StoredText {
    var id: String
    var name: String

    init(_ link: ContactLink) { (id, name) = (link.id, link.name) }
    var link: ContactLink { ContactLink(id: id, name: name) }
}

/// Who said so, in `tags`, `faces` and `people`. `no` keeps the app from adding it again.
enum Mark { static let me = "me", auto = "auto", no = "no" }
