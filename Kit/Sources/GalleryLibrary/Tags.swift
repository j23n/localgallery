import Automerge
import Foundation
import GalleryModel

/// Says what's on a photo. The app uses `ModelTagger` in `GalleryTags`.
public protocol PhotoTagger: Sendable {
    /// Raise it when a picture would get other tags than before. Then every
    /// photo gets its tags again, from its clues where they're still good.
    var version: Int { get }
    /// Raise it, and `version` too, when the models change. Then every photo
    /// is looked at again.
    var cluesVersion: Int { get }

    /// What it sees in a JPEG.
    func clues(in picture: Data) async throws -> Clues
    /// The tags for that, such as `Animals/Dog`.
    func tags(for clues: Clues) async throws -> [String]
}

/// A photo's tags, as its document has them.
struct Tags {
    /// Holds the version of the tagger that found them.
    static let field = "tagged"
    /// Holds the round of the library, and in a photo the one they're from.
    static let round = "tagRound"

    /// In the order of their names.
    var all: [String] = []
    /// Those that only the app found.
    var found: Set<String> = []
    /// Whether the person added one, or took one off.
    var isPersonal = false

    /// One that a person added stays when another device said no at the same time.
    init(_ document: Document) {
        guard let map = document.map("tags") else { return }
        for tag in document.keys(obj: map) {
            let marks = document.strings(tag, in: map)
            if marks.contains(where: { $0 != Mark.auto }) { isPersonal = true }
            if marks.contains(Mark.me) {
                all.append(tag)
            } else if marks.contains(Mark.auto), !marks.contains(Mark.no) {
                all.append(tag)
                found.insert(tag)
            }
        }
        all.sort()
    }

    /// Writes down what the app found. What the person said stays, and what
    /// the app found earlier and not this time goes.
    static func note(_ found: [String], version: Int, round: String? = nil, in document: Document) throws {
        guard let map = document.map("tags") else { return }
        let before = document.keys(obj: map), own = before.filter { Set(document.strings($0, in: map)) == [Mark.auto] }
        for tag in own where !found.contains(tag) { try document.put(tag, in: "tags", nil) }
        let said = Set(before).subtracting(own).map(ends)
        for tag in found where !own.contains(tag) && !said.contains(ends(tag)) { try document.put(tag, in: "tags", Mark.auto) }
        try document.put(obj: .ROOT, key: field, value: .Int(Int64(version)))
        if let round, document.string(Self.round) != round { try document.put(Self.round, round) }
    }

    /// Removes every tag, and that the person didn't want some.
    static func forget(in document: Document) throws {
        for tag in document.map("tags").map({ document.keys(obj: $0) }) ?? [] { try document.put(tag, in: "tags", nil) }
    }

    /// A tag's first and last part. A no to `Places/Castle` also counts for
    /// `Places/Historic/Castle`, because the app's list has changed its groups.
    private static func ends(_ tag: String) -> [Substring] {
        let parts = tag.split(separator: "/")
        return [parts.first, parts.last].compactMap(\.self)
    }
}
