import Foundation

/// The photos of a library with all that a search finds them by, ready to look
/// through. To make it takes a while in a large library, so that's for the
/// background. A search in it then takes a moment.
public struct SearchTexts: Sendable {
    private let photos: [Photo]
    /// The names and captions of all photos, one after the other, and where each
    /// photo's end.
    private var own: [UInt8] = []
    private var ownEnds: [Int] = []
    /// What many photos share: the people, places and tags. Each is there once.
    private var shared: [Shared] = []
    /// The places in `shared` for all photos, and where each photo's end.
    private var numbers: [Int32] = []
    private var numberEnds: [Int] = []

    private struct Shared: Sendable {
        var text: [UInt8]
        /// A tag counts only from the start of a word, or `car` would find every scarf.
        var isTag: Bool

        func contains(_ word: [UInt8]) -> Bool { SearchTexts.find(isTag ? [SearchTexts.gap] + word : word, in: text) }
    }

    /// Between two texts, and before each word of a tag. No word that's looked
    /// for has it.
    private static let gap = UInt8(ascii: "\n")

    /// - Parameter names: what a search finds each person by.
    public init(_ photos: [Photo], people names: [EntityID: String], placeName: (Place) -> String? = { _ in nil }) {
        self.photos = photos
        ownEnds.reserveCapacity(photos.count)
        numberEnds.reserveCapacity(photos.count)
        // Nil for what has no text.
        var people: [EntityID: Int32?] = [:], places: [Place: Int32?] = [:], tags: [String: Int32?] = [:]
        for photo in photos {
            own += Self.folded(photo.name)
            own.append(Self.gap)
            own += Self.folded(photo.caption)
            own.append(Self.gap)
            ownEnds.append(own.count)

            for person in photo.people {
                note(person, in: &people) { names[person].map { Shared(text: Self.folded($0), isTag: false) } }
            }
            if let place = photo.place {
                note(place, in: &places) { placeName(place).map { Shared(text: Self.folded($0), isTag: false) } }
            }
            for tag in photo.tags {
                note(tag, in: &tags) {
                    let words = tag.split { $0 == "/" || $0.isWhitespace }
                    return Shared(text: words.flatMap { [Self.gap] + Self.folded($0) }, isTag: true)
                }
            }
            numberEnds.append(numbers.count)
        }
    }

    private mutating func note<Key>(_ key: Key, in known: inout [Key: Int32?], _ make: () -> Shared?) {
        if known[key] == nil {
            let new = make()
            known[key] = .some(new.map { _ in Int32(shared.count) })
            if let new { shared.append(new) }
        }
        if let number = known[key] ?? nil { numbers.append(number) }
    }

    /// The photos that fit the search, in the same order. Each word of its text
    /// has to be somewhere in a photo's name, caption, tags, people or place.
    public func found(_ search: PhotoSearch) -> [Photo] {
        var fits = [Bool](repeating: true, count: photos.count)
        for word in Set(search.text.split(whereSeparator: \.isWhitespace).map(Self.folded)) where !word.isEmpty {
            keep(&fits, with: word)
        }
        let filter = search.filter
        return photos.indices.lazy.filter { fits[$0] && filter(photos[$0]) }.map { photos[$0] }
    }

    /// Leaves those that have the word.
    private func keep(_ fits: inout [Bool], with word: [UInt8]) {
        var hasWord = [Bool](repeating: false, count: photos.count)
        let isShared = shared.map { $0.contains(word) }
        if isShared.contains(true) {
            var start = 0
            for (photo, end) in numberEnds.enumerated() {
                hasWord[photo] = numbers[start..<end].contains { isShared[Int($0)] }
                start = end
            }
        }
        // Through all names and captions in one go, which is much faster than one by one.
        own.withUnsafeBytes { bytes in
            var start = 0, photo = 0
            while let place = Self.place(of: word, in: bytes, from: start) {
                while ownEnds[photo] <= place { photo += 1 }
                hasWord[photo] = true
                start = ownEnds[photo]
            }
        }
        for photo in fits.indices where !hasWord[photo] { fits[photo] = false }
    }

    private static func find(_ word: [UInt8], in text: [UInt8]) -> Bool {
        text.withUnsafeBytes { place(of: word, in: $0, from: 0) != nil }
    }

    private static func place(of word: [UInt8], in bytes: UnsafeRawBufferPointer, from start: Int) -> Int? {
        guard let base = bytes.baseAddress, start < bytes.count,
            let match = memmem(base + start, bytes.count - start, word, word.count)
        else { return nil }
        return UnsafeRawPointer(match) - base
    }

    /// The same bytes for texts that differ only in case or accents.
    private static func folded(_ text: some StringProtocol) -> [UInt8] {
        var bytes = Array(text.utf8)
        // Most texts are plain, and the system takes long for each.
        if bytes.allSatisfy({ $0 < 0x80 }) {
            for index in bytes.indices where (0x41...0x5A).contains(bytes[index]) { bytes[index] += 0x20 }
            return bytes
        }
        return Array(
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .precomposedStringWithCanonicalMapping.utf8)
    }
}
