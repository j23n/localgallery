import Foundation

/// The tags of a library, to suggest while the person types one.
public struct TagList: Hashable, Sendable {
    /// Those on the most photos first.
    public let tags: [String]

    public init(_ photos: [Photo] = []) {
        var counts: [String: Int] = [:]
        for photo in photos { for tag in photo.tags { counts[tag, default: 0] += 1 } }
        tags = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    /// The tags that a text may mean. Each of its words starts a word of the tag.
    public func matching(_ text: String, without: [String] = []) -> [String] {
        let words = Self.words(text)
        return tags.filter { tag in
            guard !without.contains(tag) else { return false }
            let parts = Self.words(tag)
            return words.allSatisfy { word in
                parts.contains { $0.range(of: word, options: Self.options.union(.anchored)) != nil }
            }
        }
    }

    /// The tag to add for a text: one that's in the library already, by its
    /// whole path or by its last part, or else the text itself.
    public func tag(for text: String) -> String {
        let parts = text.split { $0 == "/" || $0 == "›" }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let path = parts.joined(separator: "/")
        func isSame(_ one: String, _ other: String) -> Bool { one.compare(other, options: Self.options) == .orderedSame }
        return tags.first { isSame($0, path) }
            ?? (parts.count == 1 ? tags.first { isSame(Self.name(of: $0), path) } : nil) ?? path
    }

    /// The last part of a tag, such as `Lake` for `Nature/Lake`.
    public static func name(of tag: String) -> String { tag.split(separator: "/").last.map(String.init) ?? tag }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func words(_ text: String) -> [Substring] {
        text.split { $0 == "/" || $0 == "›" || $0.isWhitespace }
    }
}
