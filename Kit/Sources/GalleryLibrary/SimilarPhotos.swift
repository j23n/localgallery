import Foundation
import GalleryModel
import SyncKit

/// Finds photos of nearly the same thing that were taken shortly after each
/// other, from what the app's model saw on them.
///
/// Nothing of it is written down or synced. Every device has the same photos
/// and numbers, so it comes to the same groups.
enum SimilarFinder {
    /// What finding similar photos needs of one.
    struct Shot: Hashable, Sendable {
        var id: String
        var taken: Date
        /// Shared by the frames of one burst.
        var burst: String?
        /// The documents with its `Clues`.
        var clues: [String]

        /// Nil for a photo that's in no group: a video, one without a date, or
        /// one that the person hid or deleted.
        init?(_ entry: PhotoEntry) {
            let photo = entry.photo
            guard photo.kind == .image, photo.trashed == nil, !photo.isHidden, let taken = photo.taken else { return nil }
            self.init(id: photo.id, taken: taken.date, burst: photo.burst, clues: entry.clues)
        }

        /// The same from what the library knows all the time.
        init?(_ photo: Photo, _ note: PhotoNote) {
            guard photo.kind == .image, photo.trashed == nil, !photo.isHidden, let taken = photo.taken else { return nil }
            self.init(id: photo.id, taken: taken.date, burst: photo.burst, clues: note.clues)
        }

        init(id: String, taken: Date, burst: String? = nil, clues: [String] = []) {
            self.id = id
            self.taken = taken
            self.burst = burst
            self.clues = clues
        }
    }

    enum Limit {
        /// How long after the last photo of a group the next one may be, in
        /// seconds.
        static let pause: TimeInterval = 120
        /// How alike a photo is to the group it joins, for SigLIP 2. It comes
        /// from looking at 120 pairs of shots in a row from Open Images: above
        /// 0.92 nearly all show the same scene, and below 0.84 most don't.
        static let alike: Float = 0.88
    }

    /// The photos in the order they were taken, cut where the pause is so long
    /// that no group goes on. A photo that's alone is left out.
    static func runs(_ shots: [Shot]) -> [[Shot]] {
        var result: [[Shot]] = []
        for shot in shots.sorted(by: { ($0.taken, $0.id) < ($1.taken, $1.id) }) {
            if let last = result.last?.last, shot.taken.timeIntervalSince(last.taken) <= Limit.pause {
                result[result.count - 1].append(shot)
            } else {
                result.append([shot])
            }
        }
        return result.filter { $0.count > 1 }
    }

    private struct Group {
        var photos: [String]
        var last: Date
        var bursts: Set<String>
        var version: Int?
        /// What its photos look like together.
        var sum: [Float]

        /// The photos of a group look like its middle, so that a walk through
        /// a town doesn't become one long group.
        func likeness(to clues: Clues) -> Float {
            guard version == clues.version else { return -1 }
            let length = FaceSorter.likeness(sum, sum).squareRoot()
            return length > 0 ? FaceSorter.likeness(sum, clues.numbers) / length : -1
        }
    }

    /// The groups in one run, each in the order of time. Two scenes can take
    /// turns, so a photo is compared with every group that isn't too old.
    static func groups(_ run: [Shot], _ clues: [String: Clues]) -> [[String]] {
        var groups: [Group] = []
        for shot in run {
            let own = clues[shot.id]
            let open = groups.indices.filter { shot.taken.timeIntervalSince(groups[$0].last) <= Limit.pause }
            var place = open.first { index in shot.burst.map(groups[index].bursts.contains) ?? false }
            if place == nil, let own {
                let best = open.map { ($0, groups[$0].likeness(to: own)) }.max { $0.1 < $1.1 }
                if let best, best.1 >= Limit.alike { place = best.0 }
            }
            guard let place else {
                groups.append(Group(photos: [shot.id], last: shot.taken, bursts: Set([shot.burst].compactMap(\.self)), version: own?.version, sum: own?.numbers ?? []))
                continue
            }
            groups[place].photos.append(shot.id)
            groups[place].last = shot.taken
            if let burst = shot.burst { groups[place].bursts.insert(burst) }
            guard let own else { continue }
            if groups[place].version == nil {
                groups[place].version = own.version
                groups[place].sum = own.numbers
            } else if groups[place].version == own.version, groups[place].sum.count == own.numbers.count {
                for index in own.numbers.indices { groups[place].sum[index] += own.numbers[index] }
            }
        }
        return groups.map(\.photos).filter { $0.count > 1 }
    }
}

/// Looks for groups away from the library, which goes on meanwhile. It keeps
/// what it found, because reading the clues of a large library takes a while.
actor SimilarSearch {
    private var known: [[SimilarFinder.Shot]: [[String]]] = [:]

    /// Takes over what an earlier start of the app found for these shots.
    func remember(_ shots: [SimilarFinder.Shot], _ groups: [[String]]) {
        guard known.isEmpty else { return }
        var place: [String: Int] = [:]
        for (index, group) in groups.enumerated() { for photo in group { place[photo] = index } }
        for run in SimilarFinder.runs(shots) {
            var seen: Set<Int> = []
            known[run] = run.compactMap { place[$0.id] }.filter { seen.insert($0).inserted }.map { groups[$0] }
        }
    }

    /// - Parameter read: gets the clues of a photo; nil when they haven't all
    ///   arrived yet.
    /// - Returns: the groups, and whether all clues were there.
    func groups(_ shots: [SimilarFinder.Shot], read: @Sendable (SimilarFinder.Shot) async throws -> [Clues]?) async throws -> (groups: [[String]], isWhole: Bool) {
        var found: [[SimilarFinder.Shot]: [[String]]] = [:], result: [[String]] = [], isWhole = true
        for run in SimilarFinder.runs(shots) {
            try Task.checkCancellation()
            if let groups = known[run] {
                found[run] = groups
                result += groups
                continue
            }
            var clues: [String: Clues] = [:], isComplete = true
            for shot in run where !shot.clues.isEmpty {
                guard let all = try await read(shot) else {
                    isComplete = false
                    continue
                }
                // Two devices may have looked at it. The first with the newer
                // model counts on all of them.
                for one in all where one.version > clues[shot.id]?.version ?? -1 { clues[shot.id] = one }
            }
            let groups = SimilarFinder.groups(run, clues)
            if isComplete { found[run] = groups } else { isWhole = false }
            result += groups
        }
        known = found
        return (result, isWhole)
    }
}

extension SyncedLibrary {
    /// Looks again for similar photos, after something about photos changed.
    func startGrouping() {
        guard isUngrouped else { return }
        grouping.start { [weak self] _ in await self?.groupPhotos() }
    }

    func shots() -> [SimilarFinder.Shot] { catalog.photos.compactMap { photo in catalog.notes[photo.id].flatMap { SimilarFinder.Shot(photo, $0) } } }

    private func groupPhotos() async {
        guard isUngrouped else { return }
        isUngrouped = false
        isGrouping = true
        defer { isGrouping = false }
        let shots = shots(), began = ContinuousClock.now
        do {
            let found = try await similar.groups(shots) { [weak self] in try await self?.allClues(of: $0) }
            (isGrouping, hasAllClues) = (false, found.isWhole)
            if found.groups != catalog.similar { catalog.similar = found.groups }
            // Also when nothing is new, to write down that it's done.
            await publish()
        } catch {
            // It stopped, or the library is closing. The next start has another go.
            isUngrouped = true
            return
        }
        // While many photos come in, it leaves the processor to them.
        let took = began.duration(to: .now)
        if took > .seconds(1) { try? await Task.sleep(for: took * 5) }
    }

    /// Everything that was seen on a photo, or nil when a part isn't here yet.
    private func allClues(of shot: SimilarFinder.Shot) async throws -> [Clues]? {
        var result: [Clues] = []
        for text in shot.clues.sorted() {
            guard let id = DocumentID(text), let clues = try await engine.read(id, { Clues($0) }) ?? nil else { return nil }
            result.append(clues)
        }
        return result
    }
}
