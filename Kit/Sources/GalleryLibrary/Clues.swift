import Automerge
import Foundation
import GalleryModel
import SyncKit

/// What the app's models saw on a photo, to work its tags out from. With them
/// a better list of tags needs no other look at the photo.
public struct Clues: Hashable, Sendable {
    /// The `PhotoTagger.cluesVersion` that saw them.
    public var version: Int
    /// What the system's classifier calls what it sees.
    public var labels: [String]
    /// Numbers that are alike for pictures of alike things.
    public var numbers: [Float]

    public init(version: Int, labels: [String], numbers: [Float]) {
        self.version = version
        self.labels = labels
        self.numbers = numbers
    }
}

/// Clues are a document of their own, with a random name, so that they can be
/// erased for good. The photo's document names it.
extension Clues {
    /// Holds the names of a photo's clues in its document. Two devices that
    /// look at one photo at the same time each make some.
    static let field = "clues"

    init?(_ document: Document) {
        guard let version = document.number("version"), let labels = document.string("labels"),
              case .Scalar(.Bytes(let data))? = try? document.get(obj: .ROOT, key: "numbers") else { return nil }
        self.init(version: Int(version), labels: labels.split(separator: " ").map(String.init), numbers: FacePrints.numbers(data))
    }

    func write(to document: Document) throws {
        try document.put(obj: .ROOT, key: "version", value: .Int(Int64(version)))
        try document.put("labels", labels.joined(separator: " "))
        try document.put(obj: .ROOT, key: "numbers", value: .Bytes(FacePrints.data(numbers)))
    }
}

extension SyncedLibrary {
    /// Clues about a photo that the tagger of this app can use.
    func clues(of entry: PhotoEntry?) async throws -> Clues? {
        for id in entry?.clues ?? [] {
            guard let id = DocumentID(id), let clues = try await engine.read(id, { Clues($0) }) ?? nil else { continue }
            if clues.version == configuration.tagger?.cluesVersion { return clues }
        }
        return nil
    }

    /// The step that writes down clues in a document of their own.
    func step(_ clues: Clues) -> Step? {
        guard let id = DocumentID.random(kind: Layout.clues) else { return nil }
        return (id, { try clues.write(to: $0) })
    }

    /// The documents with clues about these photos.
    func clues(of photos: some Sequence<String>) -> [DocumentID] {
        photos.flatMap { catalog.photos[$0]?.clues ?? [] }.compactMap { DocumentID($0) }
    }
}
