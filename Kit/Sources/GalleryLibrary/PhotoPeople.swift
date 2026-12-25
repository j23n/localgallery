import Automerge
import Foundation
import GalleryModel

/// An entry in a photo's `faces`: where a face is, and who says so.
struct StoredFace: StoredText {
    /// Left, top, width and height in 1/10000 of the original's size, the
    /// right way up.
    var area: [Int]
    var by: String

    init(_ area: FaceArea, by: String) {
        self.area = [area.x, area.y, area.width, area.height].map { Int(($0 * 10000).rounded()) }
        self.by = by
    }

    /// Nil when it says no area that a face can have.
    var place: FaceArea? {
        guard area.count == 4, area.allSatisfy({ (0...10000).contains($0) }), area[2] > 0, area[3] > 0 else { return nil }
        let parts = area.map { Double($0) / 10000 }
        return FaceArea(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }
}

/// Who a photo's document says is on it. The key of an entry in `people` says
/// what it's about:
///
/// - The ID of a face: who that is.
/// - The ID of a person: they're on the photo, without a face.
/// - The IDs of a face and a person, with a space between them: that face
///   isn't theirs, so the app never gives it their name.
///
/// When a face is gone, its entry still says that the person is on the photo.
struct PhotoPeople: Hashable, Sendable {
    /// Marks of one face. Two devices can mark the same one before they meet.
    struct Marks: Hashable, Sendable {
        /// The first is the one to show and to write to.
        var ids: [String]
        var area: FaceArea
        var by: String
        var names: [StoredPerson]
        /// The people it isn't.
        var refused: Set<String>
        /// Whether the app found it, maybe besides the person.
        var isFound: Bool
    }

    private(set) var faces: [Marks] = []
    /// People on the photo without a face.
    private(set) var others: Set<String> = []

    init(_ document: Document) {
        guard let map = document.map("faces"), let people = document.map("people") else { return }
        var stored: [(id: String, area: FaceArea, by: String)] = []
        for id in document.keys(obj: map) {
            guard let face = document.string(id, in: map).flatMap({ StoredFace(text: $0) }), let area = face.place else { continue }
            stored.append((id, area, face.by))
        }
        var names: [String: [StoredPerson]] = [:], refused: [String: Set<String>] = [:]
        let known = Set(stored.map(\.id))
        for key in document.keys(obj: people) {
            if let refusal = Self.refusal(key) {
                refused[refusal.face, default: []].insert(refusal.person)
                continue
            }
            // Every device picks the same one of several values as the first.
            let values = ([document.string(key, in: people)].compactMap { $0 } + document.strings(key, in: people)).compactMap { StoredPerson(text: $0) }
            if known.contains(key) { names[key] = values } else { others.formUnion(values.prefix(1).filter { $0.by != Mark.no }.map(\.person)) }
        }

        // What the person marked counts more than what they took away, and that
        // more than what the app found.
        let order = [Mark.me: 0, Mark.no: 1]
        stored.sort { (order[$0.by] ?? 2, $0.id) < (order[$1.by] ?? 2, $1.id) }
        for face in stored {
            let own = names[face.id] ?? [], not = refused[face.id] ?? []
            if let same = faces.firstIndex(where: { $0.area.overlap(with: face.area) > 0.5 }) {
                faces[same].ids.append(face.id)
                faces[same].names += own
                faces[same].refused.formUnion(not)
                if face.by != Mark.me { faces[same].isFound = true }
            } else {
                faces.append(Marks(ids: [face.id], area: face.area, by: face.by, names: own, refused: not, isFound: face.by != Mark.me))
            }
        }
    }

    /// The faces to show, from left to right, with the people they are.
    ///
    /// - Parameter root: the person that one became part of, or nil when there's no such person.
    func shown(root: (String) -> String?) -> [Face] {
        faces.filter { $0.by != Mark.no }.map { marks in
            let name = Self.name(marks, root: root)
            return Face(id: marks.ids[0], area: marks.area, person: name?.person, isGuess: name?.by == Mark.auto)
        }.sorted { ($0.area.midX, $0.id) < ($1.area.midX, $1.id) }
    }

    /// Everyone on the photo.
    func all(root: (String) -> String?) -> Set<String> {
        Set(others.compactMap(root)).union(shown(root: root).compactMap(\.person))
    }

    /// A name that the person gave wins over the app's. The app's doesn't count
    /// once the person said no to it.
    private static func name(_ marks: Marks, root: (String) -> String?) -> StoredPerson? {
        let known = marks.names.compactMap { name in root(name.person).map { StoredPerson(person: $0, by: name.by) } }
        if let own = known.first(where: { $0.by == Mark.me }) { return own }
        let refused = Set(marks.refused.compactMap(root))
        return known.first { $0.by == Mark.auto && !refused.contains($0.person) }
    }

    func marks(_ face: String) -> Marks? { faces.first { $0.ids.contains(face) } }

    /// Whether the person said anything about who is on the photo.
    var isPersonal: Bool { !others.isEmpty || faces.contains { $0.by != Mark.auto || !$0.names.isEmpty || !$0.refused.isEmpty } }

    // MARK: Writing

    /// Removes every face and everyone, and what the person said about them.
    static func forget(in document: Document) throws {
        for key in keys(document) { try document.put(key, in: "people", nil) }
        for face in document.map("faces").map({ document.keys(obj: $0) }) ?? [] { try document.put(face, in: "faces", nil) }
    }

    private static func refusal(_ key: String) -> (face: String, person: String)? {
        let parts = key.split(separator: " ")
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
    }

    /// Gives a face a name. The person isn't on the photo without a face anymore.
    ///
    /// - Parameter same: the IDs of the person and of those who became part of them.
    static func name(_ face: Marks, _ person: String, same: Set<String>, in document: Document) throws {
        for id in face.ids.dropFirst() { try document.put(id, in: "people", nil) }
        for key in keys(document) {
            if let refusal = refusal(key), face.ids.contains(refusal.face), same.contains(refusal.person) { try document.put(key, in: "people", nil) }
        }
        try document.put(face.ids[0], in: "people", StoredPerson(person: person, by: Mark.me).text())
        try remove(same, in: document)
    }

    /// Takes a face's name away and keeps the app from giving it again.
    static func unname(_ face: Marks, _ person: String, in document: Document) throws {
        try document.put(face.ids[0] + " " + person, in: "people", StoredPerson(person: person, by: Mark.no).text())
        for id in face.ids { try document.put(id, in: "people", nil) }
    }

    /// Takes people off the photo who are on it without a face.
    static func remove(_ people: Set<String>, in document: Document) throws {
        guard let faces = document.map("faces"), let map = document.map("people") else { return }
        for key in keys(document) where refusal(key) == nil && document.string(key, in: faces) == nil {
            if let entry = document.string(key, in: map).flatMap({ StoredPerson(text: $0) }), people.contains(entry.person) { try document.put(key, in: "people", nil) }
        }
    }

    /// Removes a face with its name. One that the app found stays away.
    static func erase(_ face: Marks, in document: Document) throws {
        for key in keys(document) where face.ids.contains(refusal(key)?.face ?? key) { try document.put(key, in: "people", nil) }
        for id in face.ids { try document.put(id, in: "faces", nil) }
        if face.isFound { try document.put(face.ids[0], in: "faces", StoredFace(face.area, by: Mark.no).text()) }
    }

    private static func keys(_ document: Document) -> [String] { document.map("people").map { document.keys(obj: $0) } ?? [] }
}
