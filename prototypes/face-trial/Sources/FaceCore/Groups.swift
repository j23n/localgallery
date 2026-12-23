/// Sorts faces into groups of one person each, by their fingerprints.
///
/// It's the way the old app did it, "Chinese whispers": every face starts as a
/// group of its own and again and again joins the group it's most like. The
/// same faces in the same order always give the same groups.
public struct Similarities: Sendable {
    /// For each face, the others that are at all like it.
    private let near: [[(face: Int, likeness: Float)]]

    /// - Parameter fingerprints: each of length 1.
    /// - Parameter least: likeness below this counts as none. A grouping can't go below it later.
    public init(_ fingerprints: [[Float]], least: Float) {
        var near = [[(face: Int, likeness: Float)]](repeating: [], count: fingerprints.count)
        let size = fingerprints.first?.count ?? 0
        let all = fingerprints.flatMap { $0 }
        all.withUnsafeBufferPointer { all in
            for a in fingerprints.indices {
                for b in (a + 1)..<max(a + 1, fingerprints.count) {
                    var sum: Float = 0
                    for index in 0..<size { sum += all[a * size + index] * all[b * size + index] }
                    if sum >= least {
                        near[a].append((b, sum))
                        near[b].append((a, sum))
                    }
                }
            }
        }
        self.near = near
    }

    /// The groups, largest first. A face that's like no other is alone in one.
    public func groups(likeness least: Float) -> [[Int]] {
        var label = Array(near.indices)
        var random = SplitMix64(state: 0x10CA1_6A11E4)
        let order = near.indices.shuffled(using: &random)
        for _ in 0..<30 {
            var isDone = true
            for face in order {
                var votes: [Int: Float] = [:]
                for other in near[face] where other.likeness >= least { votes[label[other.face], default: 0] += other.likeness }
                guard let best = votes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.key != label[face] else { continue }
                label[face] = best.key
                isDone = false
            }
            if isDone { break }
        }
        return Dictionary(grouping: near.indices, by: { label[$0] }).values.sorted { ($1.count, $0[0]) < ($0.count, $1[0]) }
    }
}

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The fingerprint with length 1, so that the product of two says how alike they are.
public func unit(_ fingerprint: [Float]) -> [Float] {
    let length = fingerprint.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return length > 0 ? fingerprint.map { $0 / length } : fingerprint
}
