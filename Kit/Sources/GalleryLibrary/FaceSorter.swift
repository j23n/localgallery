import Foundation
import GalleryModel

/// Works out who the faces without a name are, from what they look like: whose
/// named faces they're most like, and which of the others belong together.
///
/// Nothing of it is written down or synced. Every device has the same faces and
/// names, so it comes to the same answer, and a name or a no counts at once.
final class FaceSorter {
    struct Input: Sendable {
        var ref: FaceRef
        /// Of length 1, so that the product of two says how alike they are.
        var print: [Float]
        var date: Date
        /// Who the person says it is.
        var name: String?
        /// Whether the photo only says that they're on it, and shows one face.
        var isImplied = false
        /// Who the person says it isn't.
        var refused: Set<String> = []
    }

    struct Result: Hashable, Codable, Sendable {
        var guesses: [FaceRef: String] = [:]
        var groups: [FaceGroup] = []
    }

    /// How alike two faces are, for SFace: two photos of one person are mostly
    /// above 0.4, and two of different people nearly always below. A library
    /// has so many pairs that "nearly always" needs some room.
    enum Limit {
        /// Two faces that may be in one group.
        static let alike: Float = 0.5
        /// A face that gets a person's name.
        static let sure: Float = 0.55
        /// How much more it takes for each of the first three faces of theirs
        /// that has no name yet. One face says little about how they look, and
        /// a wrong name is worse than none.
        static let new: Float = 0.05
        /// A group that the app asks about.
        static let likely: Float = 0.42
        /// How much less it's like the second person than like the first.
        static let apart: Float = 0.05
        /// Smaller groups are mostly passers-by.
        static let group = 3
    }

    /// The faces most like each one, kept from run to run. To compare all of
    /// them with each other is what takes long.
    private var prints: [[Float]] = []
    private var near: [[(face: Int, likeness: Float)]] = []
    private var places: [FaceRef: Int] = [:]
    private static let mostNear = 40

    func sort(_ faces: [Input]) -> Result {
        let faces = faces.sorted { ($0.date, $0.ref.photo, $0.ref.face) < ($1.date, $1.ref.photo, $1.ref.face) }
        var result = Result()
        let likenesses = compareWithPeople(faces)
        result.guesses = guesses(faces, likenesses)
        for face in faces where face.isImplied { result.guesses[face.ref] = face.name }
        let open = faces.indices.filter { faces[$0].name == nil && result.guesses[faces[$0].ref] == nil }
        learn(faces)
        result.groups = groups(open.map { faces[$0] }).map { group in
            // Asks about the person that most of them are most like.
            var votes: [String: Int] = [:]
            for ref in group { if let best = likenesses[ref]?.first, best.likeness >= Limit.likely { votes[best.person, default: 0] += 1 } }
            let top = votes.max { ($0.value, $1.key) < ($1.value, $0.key) }
            return FaceGroup(id: group.min { ($0.photo, $0.face) < ($1.photo, $1.face) } ?? group[0], faces: group,
                             likely: top.flatMap { $0.value * 2 > group.count ? $0.key : nil })
        }
        return result
    }

    // MARK: People

    /// For each face without a name, the people it's like, most alike first.
    private func compareWithPeople(_ faces: [Input]) -> [FaceRef: [(person: String, likeness: Float)]] {
        var named: [String: [Input]] = [:]
        for face in faces { if let name = face.name { named[name, default: []].append(face) } }
        // Some from all the years, because people change.
        let examples = named.mapValues { all in
            all.count <= 24 ? all.map(\.print) : (0..<24).map { all[$0 * (all.count - 1) / 23].print }
        }.sorted { $0.key < $1.key }
        var result: [FaceRef: [(person: String, likeness: Float)]] = [:]
        for face in faces where face.name == nil {
            let all = examples.compactMap { person, prints -> (person: String, likeness: Float)? in
                guard !face.refused.contains(person) else { return nil }
                // The three most alike, so that one odd photo doesn't decide.
                let best = prints.map { Self.likeness($0, face.print) }.sorted(by: >).prefix(3)
                return (person, best.reduce(0, +) / Float(max(best.count, 1)))
            }.filter { $0.likeness >= Limit.likely - Limit.apart }
            if !all.isEmpty { result[face.ref] = all.sorted { ($1.likeness, $0.person) < ($0.likeness, $1.person) } }
        }
        return result
    }

    private func guesses(_ faces: [Input], _ likenesses: [FaceRef: [(person: String, likeness: Float)]]) -> [FaceRef: String] {
        // Nobody is on a photo twice, so the most alike face gets the name.
        struct Seat: Hashable {
            var photo, person: String
        }
        let known = Dictionary(faces.compactMap { face in face.name.map { ($0, 1) } }, uniquingKeysWith: +)
        func limit(_ person: String) -> Float { Limit.sure + Limit.new * Float(max(0, 3 - known[person, default: 0])) }
        var taken: Set<Seat> = [], sure: [(ref: FaceRef, person: String, likeness: Float)] = []
        for face in faces {
            if let name = face.name { taken.insert(Seat(photo: face.ref.photo, person: name)) }
            guard let all = likenesses[face.ref], let best = all.first, best.likeness >= limit(best.person),
                  all.count == 1 || best.likeness - all[1].likeness >= Limit.apart else { continue }
            sure.append((face.ref, best.person, best.likeness))
        }
        var result: [FaceRef: String] = [:]
        for (ref, person, _) in sure.sorted(by: { ($1.likeness, $0.ref.photo, $0.ref.face) < ($0.likeness, $1.ref.photo, $1.ref.face) })
        where taken.insert(Seat(photo: ref.photo, person: person)).inserted { result[ref] = person }
        return result
    }

    // MARK: Groups

    /// Compares new faces with all others.
    private func learn(_ faces: [Input]) {
        var wanted: [FaceRef: [Float]] = [:]
        for face in faces { wanted[face.ref] = face.print }
        // After a face went or changed, it starts over.
        if places.contains(where: { wanted[$0.key] != prints[$0.value] }) {
            prints = []
            near = []
            places = [:]
        }
        for face in faces where places[face.ref] == nil {
            let new = prints.count
            var own: [(face: Int, likeness: Float)] = []
            for other in prints.indices {
                let likeness = Self.likeness(prints[other], face.print)
                guard likeness >= Limit.alike else { continue }
                Self.keep((other, likeness), in: &own)
                Self.keep((new, likeness), in: &near[other])
            }
            prints.append(face.print)
            near.append(own)
            places[face.ref] = new
        }
    }

    private static func keep(_ one: (face: Int, likeness: Float), in list: inout [(face: Int, likeness: Float)]) {
        guard list.count == mostNear else { return list.append(one) }
        guard let least = list.indices.min(by: { list[$0].likeness < list[$1].likeness }), list[least].likeness < one.likeness else { return }
        list[least] = one
    }

    /// "Chinese whispers", as the old app did it: every face starts as a group
    /// of its own, and again and again joins the group it's most like.
    private func groups(_ faces: [Input]) -> [[FaceRef]] {
        let nodes = faces.compactMap { places[$0.ref] }
        var label: [Int: Int] = [:]
        for node in nodes { label[node] = node }
        // Always the same order, but not one in which one group swallows all.
        var random = Steps(state: 0x10CA1_6A11E4)
        let order = nodes.shuffled(using: &random)
        for _ in 0..<30 {
            var isDone = true
            for node in order {
                var votes: [Int: Float] = [:]
                for other in near[node] { if let group = label[other.face] { votes[group, default: 0] += other.likeness } }
                guard let best = votes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.key != label[node] else { continue }
                label[node] = best.key
                isDone = false
            }
            if isDone { break }
        }
        var refs: [Int: FaceRef] = [:]
        for face in faces { if let place = places[face.ref] { refs[place] = face.ref } }
        return Dictionary(grouping: nodes) { label[$0] ?? $0 }.values.filter { $0.count >= Limit.group }.map { group in
            let members = Set(group)
            func weight(_ node: Int) -> Float { near[node].reduce(0) { members.contains($1.face) ? $0 + $1.likeness : $0 } }
            return group.map { ($0, weight($0)) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.compactMap { refs[$0.0] }
        }.sorted { ($1.count, $0[0].photo, $0[0].face) < ($0.count, $1[0].photo, $1[0].face) }
    }

    static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return -1 }
        return a.withUnsafeBytes { a in
            b.withUnsafeBytes { b in
                let whole = a.count / 64 * 64
                var sums = SIMD16<Float>.zero
                for offset in stride(from: 0, to: whole, by: 64) {
                    sums += a.loadUnaligned(fromByteOffset: offset, as: SIMD16<Float>.self) * b.loadUnaligned(fromByteOffset: offset, as: SIMD16<Float>.self)
                }
                var sum = sums.sum()
                for offset in stride(from: whole, to: a.count, by: 4) {
                    sum += a.loadUnaligned(fromByteOffset: offset, as: Float.self) * b.loadUnaligned(fromByteOffset: offset, as: Float.self)
                }
                return sum
            }
        }
    }

    /// SplitMix64: random enough, and the same on every device.
    private struct Steps: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
