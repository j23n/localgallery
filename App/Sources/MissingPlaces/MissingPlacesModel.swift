import Foundation
import GalleryModel
import GalleryPlaces
import Observation

/// The photos without a place, with a suggestion for most of them. Nothing gets
/// one before the person confirms it.
@MainActor @Observable
final class MissingPlacesModel {
    private(set) var found = MissingPlaces()
    private(set) var isLoaded = false
    /// How many photos got a place last, as long as that can be undone.
    private(set) var placed: Int?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The library that came while it was still busy with the one before.
    @ObservationIgnored private var next: LibraryState?
    @ObservationIgnored private var last: Confirmed?

    /// What the person confirmed, and how it was before.
    private struct Confirmed {
        var times: [EntityID: CaptureDate]
        /// Photos that the app had nothing to suggest for, because the person once
        /// took their place away.
        var removed: Set<EntityID>
        /// The photos that got their place. It's done when the library has them all.
        var writing: Task<[EntityID], Never>
    }

    /// Looks at a new state of the library. An import has many states in a row,
    /// and only the last one counts.
    func update(_ state: LibraryState) {
        next = state
        guard work == nil else { return }
        work = Task {
            while let state = next {
                next = nil
                let new = await Task.detached(priority: .utility) { MissingPlaces(state.photos, albums: state.albums) }
                    .value
                if new != found { found = new }
                isLoaded = true
            }
            work = nil
        }
    }

    /// What all suggestions come to, or only those that are nearly certain.
    func suggestions(onlyCertain: Bool) -> [EntityID: Place] {
        var all: [EntityID: Place] = [:]
        for group in found.suggested { all.merge(found.places(of: group)) { first, _ in first } }
        return onlyCertain ? all.filter { found.certain.contains($0.key) } : all
    }

    // MARK: Confirming

    /// How many photos go into the library at once. After each part, other
    /// changes can come in.
    nonisolated private static let part = 200

    /// Gives photos their places, and the times that their camera should have shown.
    /// - Parameter times: for some of the photos, or none.
    func confirm(_ places: [EntityID: Place], times: [EntityID: CaptureDate] = [:], in library: LibraryModel) {
        guard !places.isEmpty else { return }
        let photos = library.index.photos
        let ids = places.keys.sorted()
        var whole: [LibraryChange] = [.setPlaces(places)]
        if !times.isEmpty { whole.insert(.setTimes(times), at: 0) }
        // The time goes first. Its place would tell nobody that it's wrong.
        let dated = Self.parts(times.keys.sorted())
        let parts = Self.parts(ids)
        let changes =
            dated.map { part in LibraryChange.setTimes(times.filter { part.contains($0.key) }) }
            + parts.map { part in LibraryChange.setPlaces(places.filter { part.contains($0.key) }) }
        let writing = Task {
            let done = await library.perform(whole, inParts: changes)
            return parts.prefix(max(0, done - dated.count)).flatMap(Array.init)
        }
        last = Confirmed(
            times: times.reduce(into: [:]) { $0[$1.key] = photos[$1.key]?.taken },
            removed: Set(ids.filter { photos[$0]?.placeOrigin == .removed }), writing: writing)
        placed = places.count
    }

    /// Takes back what the person confirmed last.
    func undo(in library: LibraryModel) {
        guard let last else { return }
        forgetLast()
        last.writing.cancel()
        Task {
            let ids = await last.writing.value
            let times = last.times
            let forgotten = ids.filter { !last.removed.contains($0) }
            let removed = ids.filter(last.removed.contains)
            var whole: [LibraryChange] = []
            var parts: [LibraryChange] = []
            func add(_ ids: [EntityID], _ change: ([EntityID]) -> LibraryChange) {
                guard !ids.isEmpty else { return }
                whole.append(change(ids))
                parts += Self.parts(ids).map { change(Array($0)) }
            }
            add(forgotten) { .forgetPlaces($0) }
            add(removed) { .setPlace($0, nil) }
            add(times.keys.sorted()) { ids in
                .setTimes(Dictionary(uniqueKeysWithValues: ids.compactMap { id in times[id].map { (id, $0) } }))
            }
            _ = await library.perform(whole, inParts: parts)
        }
    }

    func forgetLast() { (last, placed) = (nil, nil) }

    nonisolated private static func parts(_ ids: [EntityID]) -> [Set<EntityID>] {
        stride(from: 0, to: ids.count, by: part).map { Set(ids[$0..<min($0 + part, ids.count)]) }
    }
}

/// Photos that the person picks from a longer list.
struct PhotoPicks: Equatable {
    private(set) var ids: Set<EntityID> = []
    /// Where a range starts.
    private var last: EntityID?

    var isEmpty: Bool { ids.isEmpty }
    func contains(_ id: EntityID) -> Bool { ids.contains(id) }
    func contains(all photos: [EntityID]) -> Bool { !photos.isEmpty && ids.isSuperset(of: photos) }

    mutating func toggle(_ id: EntityID) {
        if ids.remove(id) == nil { ids.insert(id) }
        last = id
    }

    /// Picks all of them, or none when they all were.
    mutating func toggle(all photos: [EntityID]) {
        if contains(all: photos) { ids.subtract(photos) } else { ids.formUnion(photos) }
        last = nil
    }

    /// Picks everything from the last one to this one.
    mutating func extend(to id: EntityID, in photos: [EntityID]) {
        guard let last, let start = photos.firstIndex(of: last), let end = photos.firstIndex(of: id) else {
            ids.insert(id)
            self.last = id
            return
        }
        ids.formUnion(photos[min(start, end)...max(start, end)])
        self.last = id
    }

    mutating func clear() { self = PhotoPicks() }
}
