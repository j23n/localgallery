import Automerge
import Foundation
import GalleryModel

/// Says what's on a photo. The app uses `SystemTagger`.
public protocol PhotoTagger: Sendable {
    /// The names of what it sees in a JPEG, as the classifier calls them.
    func labels(in picture: Data) async throws -> [String]
}

/// A photo's tags, as its document has them.
struct Tags {
    /// Raise it to have every photo looked at again, such as after a change to
    /// `TagNames`.
    static let version = 1
    /// Holds the version that looked at the photo.
    static let field = "tagged"

    /// In the order of their names.
    var all: [String] = []
    /// Those that only the app found.
    var found: Set<String> = []

    /// One that a person added stays when another device said no at the same time.
    init(_ document: Document) {
        guard let map = document.map("tags") else { return }
        for tag in document.keys(obj: map) {
            let marks = document.strings(tag, in: map)
            if marks.contains(Mark.me) {
                all.append(tag)
            } else if marks.contains(Mark.auto), !marks.contains(Mark.no) {
                all.append(tag)
                found.insert(tag)
            }
        }
        all.sort()
    }

    /// Writes down what the app found. What the person said stays, and what an
    /// earlier look found and this one didn't goes.
    static func note(_ found: [String], in document: Document) throws {
        guard let map = document.map("tags") else { return }
        let before = document.keys(obj: map).filter { document.strings($0, in: map) == [Mark.auto] }
        for tag in before where !found.contains(tag) { try document.put(tag, in: "tags", nil) }
        for tag in found where document.string(tag, in: map) == nil { try document.put(tag, in: "tags", Mark.auto) }
        try document.put(obj: .ROOT, key: field, value: .Int(Int64(version)))
    }
}
