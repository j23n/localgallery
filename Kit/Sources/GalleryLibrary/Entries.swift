import Automerge
import Foundation
import GalleryModel
import SyncKit

/// A field's values from devices that set it at the same time, and who did.
struct Contest: Hashable, Codable, Sendable {
    /// In the same order on every device.
    var values: [String]
    var shown: String?
    var writers: [String: Writer]

    /// Nil when there's nothing to ask.
    init?(_ key: String, in fields: Fields, _ history: () -> History) {
        values = fields.strings(key)
        guard values.count > 1 else { return nil }
        shown = fields.string(key)
        let history = history()
        writers = [:]
        for value in values { writers[value] = history.writer(of: key, value) }
    }

    var date: Date { writers.values.map(\.date).max() ?? .distantPast }
}

/// What a photo's document says, read once and kept in memory.
struct PhotoEntry: Hashable, Codable, Sendable {
    /// Without the names of its editors and without what's on this device.
    var photo: Photo
    var hash: String
    /// Which version of the tagger found its tags; 0 if none did.
    var tagged: Int
    /// The library's `tagRound` in which its tags were found.
    var tagRound: String?
    /// Whether the person added a tag, or took one off.
    var hasOwnTags: Bool
    /// The documents with its `Clues`.
    var clues: [String]
    /// Whether the person chose from it and the photos like it.
    var isChosen: Bool
    /// The `FacePrints.round` in which it was last looked at for faces.
    var faced: String?
    var blobs: [String: BlobReference]
    /// Which of its blobs are on this device, by name.
    var here: Set<String> = []
    /// The RAW file's name.
    var rawName: String?
    var editors: [EditID: Writer]
    /// The extensions of the finished pictures' files.
    var finished: [EditID: String]
    /// What was imported from another app, by its ID there.
    var sources: [String: StoredSource]
    /// As the document has them, also those that became part of another.
    var people: PhotoPeople
    var contests: [String: Contest]
    /// Set when it was deleted by someone who didn't know of another change.
    var comeback: Comeback?
    /// Who took it out of Recently Deleted last. Several, if they did so at
    /// the same time.
    private var restores: [StoredRestore]

    struct Comeback: Hashable, Codable, Sendable {
        var by: Writer
        var change: Writer
        var fields: [ChangedField]
    }

    /// Holds whether the person chose from the photo and those like it.
    static let chosen = "chosen"

    static let asked = ["taken", "place", "caption", "edit"]
    /// The fields whose changes count as the person's, and what to call them.
    private static let personal: [(key: String, field: ChangedField)] = [
        ("edit", .edit), ("taken", .taken), ("place", .place), ("caption", .caption), ("tags", .tags), ("people", .people), ("favorite", .favorite), (Self.chosen, .chosen),
    ]

    /// Nil while the photo isn't complete, such as when its import stopped.
    init?(_ id: DocumentID, _ document: Document) {
        let fields = Fields(document)
        guard let name = fields.string("name"), let hash = fields.string("hash"), let added = fields.string("added").flatMap(Stamp.date) else { return nil }
        self.hash = hash
        tagged = fields.number(Tags.field).map { Int($0) } ?? 0
        tagRound = fields.string(Tags.round)
        clues = fields.strings(Clues.field)
        isChosen = fields.flag(Self.chosen) ?? false
        faced = fields.string(FacePrints.field)
        rawName = fields.string("rawName")
        var history: History?
        func readHistory() -> History {
            let result = history ?? History(document)
            history = result
            return result
        }

        blobs = [:]
        for key in fields.keys where key.hasPrefix("blob.") {
            if let reference = fields.string(key).flatMap({ BlobReference($0) }) { blobs[String(key.dropFirst(5))] = reference }
        }

        sources = StoredSource.all(in: fields)

        var edits: [PhotoEdit] = []
        editors = [:]
        finished = [:]
        let storedEdits = fields.map("edits")
        for key in storedEdits.keys {
            guard let stored = storedEdits.string(key).flatMap({ StoredEdit(text: $0) }), let at = Stamp.date(stored.at) else { continue }
            editors[key] = Writer(device: stored.device, date: at)
            finished[key] = stored.file
            edits.append(PhotoEdit(id: key, steps: stored.steps, base: stored.base == StoredEdit.original ? nil : stored.base,
                                   author: Author(device: "", deviceKind: .mac, date: at), isLive: blobs["live." + key] != nil,
                                   fileExtension: blobs["render." + key] == nil ? nil : stored.file))
        }
        edits.sort { ($0.author.date, $0.id) < ($1.author.date, $1.id) }

        people = PhotoPeople(fields)

        let touched = fields.strings("touched")
        let deletions = fields.strings("trashed").compactMap { StoredTrash(text: $0) }
        let informed = deletions.filter { Set($0.seen).isSuperset(of: touched) }
        let trashed = informed.compactMap { Stamp.date($0.at) }.max()

        restores = trashed == nil ? fields.strings("restored").compactMap { StoredRestore(text: $0) } : []
        contests = [:]
        if trashed == nil { for key in Self.asked { contests[key] = Contest(key, in: fields, readHistory) } }

        if trashed == nil, let deletion = deletions.max(by: { ($0.at, $0.device) < ($1.at, $1.device) }), let text = try? deletion.text() {
            let news = readHistory().changed(unknownTo: "trashed", text, among: Self.personal.map(\.key))
            let by = Writer(device: deletion.device, date: Stamp.date(deletion.at) ?? .distantPast)
            comeback = Comeback(by: by, change: news.last ?? by, fields: Self.personal.filter { news.fields.contains($0.key) }.map(\.field))
        }

        let tags = Tags(fields)
        hasOwnTags = tags.isPersonal
        let shown = fields.string("edit"), kind = fields.string("type") ?? ""
        photo = Photo(
            id: id.description, name: name, kind: kind.hasPrefix("video/") ? .video : .image,
            width: Int(fields.number("width") ?? 0), height: Int(fields.number("height") ?? 0), duration: fields.number("duration"),
            camera: fields.string("camera"), originalBytes: Int64(blobs["original"]?.size ?? 0), added: added,
            taken: fields.string("taken").flatMap { CaptureDate(text: $0) }, place: fields.string("place").flatMap { Place(text: $0) },
            caption: fields.string("caption") ?? "", isFavorite: fields.flag("favorite") ?? false, isHidden: fields.flag("hidden") ?? false,
            trashed: trashed, tags: tags.all, foundTags: tags.found, people: [], edits: edits, shownEdit: edits.contains { $0.id == shown } ? shown : nil,
            burst: fields.string("burst"), isPick: fields.flag("pick") ?? true, isLive: blobs["live"] != nil, hasRaw: blobs["raw"] != nil,
            onDevice: [])
    }

    /// Whether to ask SyncKit if the photo was erased on another device.
    var mayHaveBeenErased: Bool { comeback == nil && !restores.isEmpty }

    mutating func noteErasure(_ erasure: Revival) {
        guard mayHaveBeenErased, !restores.contains(where: { $0.erasure == StoredRestore.erasure(erasure) }),
              let last = restores.max(by: { ($0.at, $0.device) < ($1.at, $1.device) }) else { return }
        comeback = Comeback(by: Writer(device: erasure.deletedOn, date: erasure.deletedAt),
                            change: Writer(device: last.device, date: Stamp.date(last.at) ?? .distantPast), fields: [.restored])
    }

    /// Notes which of its files are on this device.
    mutating func lookForFiles(_ engine: SyncEngine) {
        here = Set(blobs.filter { engine.isOnDevice($0.value) }.keys)
        photo.onDevice = []
        if here.contains(Self.blob(.thumb, photo.shownEdit)) { photo.onDevice.insert(.thumb) }
        if here.contains(Self.blob(.preview, photo.shownEdit)) { photo.onDevice.insert(.preview) }
        if here.contains("original") { photo.onDevice.insert(.original) }
    }

    /// The pictures to have on every device, for each version that may be shown.
    func reference(_ size: PictureSize, _ edit: EditID?) -> BlobReference? { blobs[Self.blob(size, edit)] }

    static func blob(_ size: PictureSize, _ edit: EditID?) -> String {
        (size == .thumb ? "thumb" : "preview") + (edit.map { "." + $0 } ?? "")
    }
}

struct AlbumEntry: Hashable, Codable, Sendable {
    var album: Album
    /// Set when it was deleted by someone who didn't know of another change.
    var comeback: Comeback?
    /// The deletions after which the person kept it.
    private var kept: Set<String>

    struct Comeback: Hashable, Codable, Sendable {
        var by: Writer
        var change: Writer
        /// What `kept` says once the person keeps it.
        var deletion: String
    }

    init?(_ id: DocumentID, _ document: Document) {
        guard let name = document.string("name") else { return nil }
        var places: [(place: String, photo: String)] = []
        let photos = Fields(document, document.map("photos"))
        for photo in photos.keys { if let place = photos.string(photo) { places.append((place, photo)) } }
        places.sort { $0 < $1 }
        album = Album(id: id.description, name: name, kind: document.string("kind").flatMap { Album.Kind(rawValue: $0) } ?? .album,
                      parent: document.string("parent"), order: document.string("order") ?? "", cover: document.string("cover"), photos: places.map(\.photo))
        kept = Set(document.strings("kept"))
    }

    mutating func noteDeletion(_ revival: Revival) {
        let deletion = StoredRestore.erasure(revival)
        guard !kept.contains(deletion) else { return }
        comeback = Comeback(by: Writer(device: revival.deletedOn, date: revival.deletedAt),
                            change: Writer(device: revival.editedOn, date: revival.editedAt), deletion: deletion)
    }
}

struct PersonEntry: Hashable, Codable, Sendable {
    var person: Person
    /// The person this one became part of.
    var merged: String?
    var contest: Contest?
    var added: Writer?

    init?(_ id: DocumentID, _ document: Document) {
        guard let name = document.string("name") else { return nil }
        person = Person(id: id.description, name: name, isHidden: document.flag("hidden") ?? false, isFeatured: document.flag("featured") ?? false,
                        cover: document.string("cover"), contact: document.string("contact").flatMap { StoredContact(text: $0) }?.link)
        merged = document.string("merged")
        contest = Contest("name", in: Fields(document)) { History(document) }
        if let first = document.getHistory().first.flatMap({ document.change(hash: $0) }) {
            added = Writer(device: SyncEngine.writer(of: first.actorId), date: first.timestamp)
        }
    }
}

/// What `library:main` says.
struct LibraryEntry: Hashable, Codable, Sendable {
    /// Pairs of people with one name that the person keeps apart.
    var apart: Set<String> = []
    var hiddenMemories: Set<String> = []
    /// Whether the app finds tags itself.
    var findsTags = true
    /// Is new after each reset of the tags. What was found in another round
    /// doesn't count. Nil until the first.
    var tagRound: String?
    /// Which round of finding faces the library is in. Empty when that's
    /// turned off, nil until the person was asked.
    var faceRound: String?

    init() {}
    init(_ document: Document) {
        func keys(_ name: String) -> Set<String> { document.map(name).map { Set(document.keys(obj: $0)) } ?? [] }
        apart = keys("apart")
        hiddenMemories = keys("hiddenMemories")
        findsTags = document.flag("findsTags") ?? true
        tagRound = document.string(Tags.round)
        faceRound = document.string("faceRound")
    }

    /// Whether what the app found on a photo is from before the last reset.
    func isOutdated(_ round: String?) -> Bool { tagRound != nil && round != tagRound }

    static func pair(_ a: String, _ b: String) -> String { min(a, b) + " " + max(a, b) }
}
