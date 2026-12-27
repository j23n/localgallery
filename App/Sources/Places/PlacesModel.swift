import Foundation
import GalleryModel
import GalleryPlaces
import Observation

/// Where the library's photos were taken: by town and country, and on a map.
@MainActor @Observable
final class PlacesModel {
    private(set) var found = PhotoPlaces()
    private(set) var map = PhotoMap([])
    /// All photos on the map. Nil when there's none.
    private(set) var area: MapArea?
    /// How many photos are on the map.
    var count: Int { pins.count }
    /// Another one for each new `map`.
    private(set) var version = 0
    private(set) var isLoaded = false
    private var pins: [Pin] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The library that came while it was still busy with the one before.
    @ObservationIgnored private var next: LibraryState?

    /// What the map depends on. Most changes to the library leave it as it is.
    private struct Pin: Equatable, Sendable {
        var photo: EntityID
        var place: Place
    }

    private struct Result: Sendable {
        var found: PhotoPlaces
        var pins: [Pin]
        /// Nil when the map stays.
        var map: (map: PhotoMap, area: MapArea?)?
    }

    /// Sorts the photos of the library's first state, before there's a screen.
    func prepare(_ state: LibraryState) async { show(await Task.detached { Self.sort(state, old: []) }.value) }

    /// Sorts the photos of a new state of the library. An import has many
    /// states in a row, and only the last one counts.
    func update(_ state: LibraryState) {
        next = state
        guard work == nil else { return }
        work = Task {
            while let state = next {
                next = nil
                let old = pins
                show(await Task.detached(priority: .utility) { Self.sort(state, old: old) }.value)
            }
            work = nil
        }
    }

    private nonisolated static func sort(_ state: LibraryState, old: [Pin]) -> Result {
        let hidden = Set(state.people.filter(\.isHidden).map(\.id)), grid = state.photos.browsable
        let pins = grid.compactMap { photo in
            photo.place.flatMap { PhotoMap.isOnMap($0) ? Pin(photo: photo.id, place: $0) : nil }
        }
        PlaceNames.shared.learn(grid.compactMap(\.place))
        return Result(
            found: PhotoPlaces(grid, unwanted: hidden), pins: pins,
            map: pins == old ? nil : (PhotoMap(grid), MapArea(around: pins.map(\.place))))
    }

    private func show(_ result: Result) {
        if found != result.found { found = result.found }
        if let new = result.map {
            pins = result.pins
            map = new.map
            area = new.area
            version += 1
        }
        isLoaded = true
    }
}
