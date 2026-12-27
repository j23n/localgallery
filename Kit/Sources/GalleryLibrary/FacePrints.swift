import Automerge
import Foundation
import GalleryModel
import SyncKit

/// A face that the app found on a picture.
public struct FoundFace: Hashable, Sendable {
    public var area: FaceArea
    /// Numbers that are alike for two photos of one person. Nil when the face is
    /// too small or too blurred to tell.
    public var print: [Float]?

    public init(area: FaceArea, print: [Float]? = nil) {
        self.area = area
        self.print = print
    }
}

/// Finds faces. The app uses the models in `GalleryFaces`.
public protocol FaceFinder: Sendable {
    func faces(in picture: Data) async throws -> [FoundFace]
}

/// What the faces on one photo look like: a document of its own, with a random
/// name, so that it can be erased for good. Two devices that look at one photo
/// at the same time make one each.
struct FacePrints: Hashable, Sendable {
    /// Raise it when the models change. Then every photo is looked at again.
    static let version = 1
    /// Holds the round in which a photo was looked at.
    static let field = "faced"

    /// The photo's ID.
    var photo: String
    var round: String
    /// By the ID of the face. The numbers are of length 1.
    var prints: [String: [Float]] = [:]

    /// The name of a round: the version of the models, and what's new each time
    /// the person turns finding on, because it's forgotten when they turn it off.
    static func round(_ token: String) -> String { "\(version)/\(token)" }

    /// Whether what's from one round is as good as what's from another: it's
    /// since the same yes, and from the same models or newer ones. A device
    /// with an older app leaves alone what a newer one saw.
    static func covers(_ one: String, _ other: String) -> Bool {
        let one = one.split(separator: "/"), other = other.split(separator: "/")
        guard one.count == 2, other.count == 2, one[1] == other[1], let new = Int(one[0]), let old = Int(other[0]) else { return false }
        return new >= old
    }

    init(photo: String, round: String, prints: [String: [Float]]) {
        self.photo = photo
        self.round = round
        self.prints = prints
    }

    init?(_ document: Document) {
        guard let photo = document.string("photo"), let round = document.string("round") else { return nil }
        self.photo = photo
        self.round = round
        for key in document.keys(obj: .ROOT) where key.hasPrefix("face.") {
            guard case .Scalar(.Bytes(let data))? = try? document.get(obj: .ROOT, key: key) else { continue }
            prints[String(key.dropFirst(5))] = Self.numbers(data)
        }
    }

    static func write(_ prints: [String: [Float]], of photo: String, round: String, to document: Document) throws {
        try document.put("photo", photo)
        try document.put("round", round)
        for (face, print) in prints.sorted(by: { $0.key < $1.key }) { try document.put(obj: .ROOT, key: "face." + face, value: .Bytes(data(print))) }
    }

    /// One byte for each number is exact enough.
    static func data(_ print: [Float]) -> Data {
        let most = print.map(abs).max() ?? 0
        return Data(print.map { UInt8(bitPattern: Int8(most > 0 ? ($0 / most * 127).rounded() : 0)) })
    }

    static func numbers(_ data: Data) -> [Float] {
        let raw = data.map { Float(Int8(bitPattern: $0)) }, length = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? raw.map { $0 / length } : raw
    }
}

/// What to write down after a look at a photo.
struct FaceNotes: Sendable {
    /// Faces that weren't marked before.
    var new: [String: FaceArea] = [:]
    /// Marks from an earlier look that this one doesn't confirm.
    var gone: [String] = []
    var prints: [String: [Float]] = [:]

    /// A face that's marked already keeps its mark, with its name. One that the
    /// person took away stays away.
    init(_ found: [FoundFace], on people: PhotoPeople?) {
        var seen: Set<String> = []
        for face in found {
            guard let area = face.area.inside else { continue }
            let id: String
            if let marks = people?.faces.filter({ $0.area.overlap(with: area) > 0.4 }).max(by: { $0.area.overlap(with: area) < $1.area.overlap(with: area) }) {
                guard marks.by != Mark.no, seen.isDisjoint(with: marks.ids) else { continue }
                id = marks.ids[0]
                seen.formUnion(marks.ids)
            } else {
                id = Face.newID()
                new[id] = area
            }
            prints[id] = face.print
        }
        for marks in people?.faces ?? [] where marks.by == Mark.auto && marks.names.isEmpty && seen.isDisjoint(with: marks.ids) { gone += marks.ids }
    }

    func note(in document: Document, round: String) throws {
        for (id, area) in new.sorted(by: { $0.key < $1.key }) { try document.put(id, in: "faces", StoredFace(area, by: Mark.auto).text()) }
        for id in gone { try document.put(id, in: "faces", nil) }
        try document.put(FacePrints.field, round)
    }
}

extension SyncedLibrary {
    /// The round to look at photos in. Nil when finding faces is off.
    var faceRound: String? { catalog.library.faceRound.flatMap { $0.isEmpty ? nil : FacePrints.round($0) } }

    /// The steps that write down which faces are on a photo.
    func steps(_ found: [FoundFace], on photo: DocumentID, round: String) throws -> (photo: @Sendable (Document) throws -> Void, others: [Step]) {
        let notes = FaceNotes(found, on: catalog.photos[photo.description]?.people), text = photo.description
        let own: @Sendable (Document) throws -> Void = { try notes.note(in: $0, round: round) }
        guard !notes.prints.isEmpty, let id = DocumentID.random(kind: Layout.prints) else { return (own, []) }
        let step: Step = (id, { try FacePrints.write(notes.prints, of: text, round: round, to: $0) })
        return (own, [step])
    }

    /// The documents about the faces on these photos.
    func prints(of photos: some Sequence<String>) -> [DocumentID] {
        let photos = Set(photos)
        return catalog.prints.filter { photos.contains($0.value.photo) }.keys.compactMap { DocumentID($0) }
    }

    /// Deletes what faces look like once nobody may know it anymore: finding is
    /// off, or it's from an earlier round and there's a newer one.
    func dropOldPrints() async throws {
        guard let token = catalog.library.faceRound else { return }
        let round = FacePrints.round(token)
        let known = Set(catalog.prints.values.filter { $0.round == round }.map(\.photo))
        let old = catalog.prints.filter { _, prints in
            if token.isEmpty || !prints.round.hasSuffix("/" + token) { return true }
            return known.contains(prints.photo) && !FacePrints.covers(prints.round, round)
        }.keys.compactMap { DocumentID($0) }
        guard !old.isEmpty else { return }
        try await engine.edit([], deleting: old)
        try await refresh(old)
    }

    // MARK: Sorting

    /// Works out again who the faces are, after something about them changed.
    func startSorting() {
        guard isUnsorted else { return }
        sorting.start { [weak self] _ in await self?.sortFaces() }
    }

    private func sortFaces() async {
        guard isUnsorted else { return }
        isUnsorted = false
        isSortingFaces = true
        let faces = facesToSort(), began = ContinuousClock.now
        let result = await sorter.sort(faces)
        (isSortingFaces, hasNewGroups) = (false, true)
        if result != catalog.sorted {
            catalog.sorted = result
            await publish()
        }
        keepSometimes()
        // While many photos come in, it leaves the processor to them.
        let took = began.duration(to: .now)
        if took > .seconds(1) { try? await Task.sleep(for: took * 5) }
    }

    private func facesToSort() -> [FaceSorter.Input] {
        guard let round = faceRound else { return [] }
        var prints: [String: [String: [Float]]] = [:]
        // Every device goes by the same one of two documents about a photo.
        for (_, entry) in catalog.prints.sorted(by: { $0.key > $1.key }) where entry.round == round {
            prints[entry.photo, default: [:]].merge(entry.prints) { _, new in new }
        }
        var result: [FaceSorter.Input] = []
        for (id, prints) in prints {
            guard let entry = catalog.photos[id], entry.photo.trashed == nil else { continue }
            let people = entry.people, first = result.count
            for marks in people.faces where marks.by != Mark.no {
                guard let print = marks.ids.lazy.compactMap({ prints[$0] }).first else { continue }
                let name = marks.names.first { $0.by == Mark.me && catalog.people[$0.person] != nil }.map { catalog.root($0.person) }
                result.append(FaceSorter.Input(ref: FaceRef(photo: id, face: marks.ids[0]), print: print, date: entry.photo.sortDate, name: name,
                                               refused: Set(marks.refused.map(catalog.root))))
            }
            // One face and one name without a face: that's them.
            let others = Set(people.others.filter { catalog.people[$0] != nil }.map(catalog.root))
            if people.faces.count(where: { $0.by != Mark.no }) == 1, result.count == first + 1, result[first].name == nil, others.count == 1, let other = others.first,
               !result[first].refused.contains(other) {
                result[first].name = other
                result[first].isImplied = true
            }
        }
        return result
    }
}

/// Runs the sorter away from the library, which goes on meanwhile.
actor FaceSorting {
    private let sorter = FaceSorter()
    func sort(_ faces: [FaceSorter.Input]) -> FaceSorter.Result { sorter.sort(faces) }
}
