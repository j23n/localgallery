import Foundation
import GalleryLibrary

/// Turns what was seen on a picture into tags, without the picture.
struct TagFinder: Sendable {
    /// They're on many photos and say little about any.
    static let background: Set<String> = ["Nature/Sky/Blue Sky", "Nature/Sky/Clouds", "Nature/Plants/Grass", "Nature/Plants/Tree"]

    let list: TagList
    let chooser: TagChooser

    /// - Parameter folder: the one with the list and its numbers.
    init(folder: URL) throws {
        func read(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
        list = try TagList(String(decoding: read("tags.txt"), as: UTF8.self))
        let choice = try JSONDecoder().decode(TagChooser.Choice.self, from: read("choice.json"))
        guard let chooser = try TagChooser(list, words: read("words.bin"), choice: choice) else { throw CocoaError(.fileReadCorruptFile) }
        self.chooser = chooser
    }

    /// The app's own.
    static func own() throws -> TagFinder {
        guard let folder = Bundle.module.url(forResource: "Tags", withExtension: nil) else { throw CocoaError(.fileNoSuchFile) }
        return try TagFinder(folder: folder)
    }

    /// What the classifier and SigLIP 2 found together. Each finds things that
    /// the other misses.
    func tags(for clues: Clues) -> [String] {
        let all = Set(clues.labels.compactMap { list.labels[$0] }).union(chooser.tags(for: clues.numbers))
        let telling = all.subtracting(Self.background)
        return (telling.isEmpty ? all : telling).sorted()
    }
}
