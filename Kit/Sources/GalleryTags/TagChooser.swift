import Foundation

/// Decides which tags of the list fit a picture.
///
/// SigLIP 2 gives every tag a score, but a good score for one tag is a poor one
/// for another. So a small formula looks at the score, at how it compares with
/// the best ones on this picture, and at how the tag's group did. Its numbers
/// come from photos whose tags people had confirmed or refused
/// (`tools/tag-model/learn.py`).
struct TagChooser: Sendable {
    /// What `choice.json` holds.
    struct Choice: Decodable, Sendable {
        /// How sure a tag has to be, from 0 to 1.
        var limit: Float
        /// How many tags a picture gets at most.
        var most: Int
        /// Turn a likeness into SigLIP's score.
        var scale, bias: Float
        /// One for each number in `facts(_:)`.
        var weights: [Float]
        /// One for each tag.
        var offsets: [Float]
    }

    /// How many numbers say what a picture or a word means.
    static let size = 768

    private let paths: [String]
    /// For each tag, its numbers, of length 1.
    private let words: [[Float]]
    private let choice: Choice
    /// Which tags share their first part, and which all parts but the last.
    private let groups: [[Int]]

    init?(_ list: TagList, words: Data, choice: Choice) {
        guard words.count == list.paths.count * Self.size, choice.offsets.count == list.paths.count, choice.weights.count == 8, list.paths.count >= 5 else { return nil }
        paths = list.paths
        self.choice = choice
        self.words = list.paths.indices.map { row in
            Self.unit(words.dropFirst(row * Self.size).prefix(Self.size).map { Float(Int8(bitPattern: $0)) })
        }
        func number(_ part: (String) -> Substring) -> [Int] {
            var known: [Substring: Int] = [:]
            return list.paths.map { path in
                let name = part(path), number = known[name] ?? known.count
                known[name] = number
                return number
            }
        }
        groups = [number { $0.prefix { $0 != "/" } }, number { $0[..<($0.lastIndex(of: "/") ?? $0.endIndex)] }]
    }

    /// The tags for a picture, the surest first.
    /// - Parameter numbers: what SigLIP 2 says about it, of length 1.
    func tags(for numbers: [Float]) -> [String] {
        let sure = sureness(of: numbers)
        return sure.indices.filter { sure[$0] >= choice.limit }.sorted { sure[$0] > sure[$1] }.prefix(choice.most).map { paths[$0] }
    }

    /// How sure each tag is, from 0 to 1.
    func sureness(of numbers: [Float]) -> [Float] {
        guard numbers.count == Self.size else { return [] }
        let scores = words.map { word in
            choice.scale * Self.product(word, numbers) + choice.bias
        }
        return zip(facts(scores), choice.offsets).map { facts, offset in
            1 / (1 + exp(-offset - Self.product(facts, choice.weights)))
        }
    }

    /// Eight numbers for each tag. `facts` in `learn.py` works out the same.
    private func facts(_ scores: [Float]) -> [[Float]] {
        let best = scores.sorted(by: >), all = Self.most(scores)
        var result = scores.map { [$0, $0 - best[0], $0 - best[4], $0 - all] }
        for group in groups {
            var members: [[Float]] = Array(repeating: [], count: (group.max() ?? 0) + 1)
            for (tag, score) in scores.enumerated() { members[group[tag]].append(score) }
            let sums = members.map(Self.most), tops = members.map { $0.max() ?? 0 }
            for (tag, score) in scores.enumerated() { result[tag] += [sums[group[tag]] - all, score - tops[group[tag]]] }
        }
        return result
    }

    /// Like the largest, but every number counts a bit.
    private static func most(_ numbers: [Float]) -> Float {
        let top = numbers.max() ?? 0
        return log(numbers.reduce(0) { $0 + exp($1 - top) }) + top
    }

    private static func product(_ a: [Float], _ b: [Float]) -> Float {
        var sum: Float = 0
        for index in a.indices { sum += a[index] * b[index] }
        return sum
    }

    static func unit(_ numbers: [Float]) -> [Float] {
        let length = numbers.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? numbers.map { $0 / length } : numbers
    }
}
