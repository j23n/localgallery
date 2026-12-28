import Foundation
import GalleryModel
import Observation

/// How the person sorted the photos on each screen, on this device.
@MainActor @Observable
final class SortOrders {
    private var photos: [String: PhotoOrder]
    var similar: SimilarOrder { didSet { defaults?.set(similar.rawValue, forKey: Self.similarKey) } }
    @ObservationIgnored private let defaults: UserDefaults?
    /// What was sorted last. A screen asks for the same photos again and again.
    @ObservationIgnored private var last: (ids: [EntityID], order: PhotoOrder, sorted: [Photo])?
    /// How often the photos may have changed.
    @ObservationIgnored private var changes = 0

    static let photosKey = "photoOrders"
    static let similarKey = "similarOrder"

    /// - Parameter defaults: where they are kept. Nil forgets them.
    init(_ defaults: UserDefaults? = nil) {
        self.defaults = defaults
        photos = (defaults?.dictionary(forKey: Self.photosKey) ?? [:])
            .compactMapValues { ($0 as? String).flatMap { PhotoOrder(text: $0) } }
        similar = defaults?.string(forKey: Self.similarKey).flatMap { SimilarOrder(rawValue: $0) } ?? .newest
    }

    /// Nil when the person didn't choose one.
    subscript(source: PhotoSource) -> PhotoOrder? {
        get { photos[Self.name(source)] }
        set {
            photos[Self.name(source)] = newValue
            defaults?.set(photos.mapValues(\.text), forKey: Self.photosKey)
        }
    }

    /// Every album and person has an order of their own. Other screens share
    /// one with those of the same kind.
    private static func name(_ source: PhotoSource) -> String {
        switch source {
        case .all: "photos"
        case .favorites: "favorites"
        case .hidden: "hidden"
        case .trashed: "trashed"
        case .month: "month"
        case .album(let id), .person(let id): id
        case .tag: "tag"
        case .memory: "memory"
        case .place: "place"
        case .spot: "spot"
        case .search: "search"
        }
    }

    func sort(_ photos: [Photo], by order: PhotoOrder) -> [Photo] {
        let ids = photos.map(\.id)
        if let last, last.order == order, last.ids == ids { return last.sorted }
        let sorted = photos.sorted(by: order)
        last = (ids, order, sorted)
        return sorted
    }

    /// The same beside the screens, which then get it from `sort` at once.
    func sortAhead(_ photos: [Photo], by order: PhotoOrder) async -> [Photo] {
        let before = changes
        let new = await Task.detached { (photos.map(\.id), photos.sorted(by: order)) }.value
        if !Task.isCancelled, changes == before { last = (new.0, order, new.1) }
        return new.1
    }

    /// The photos may have changed.
    func forgetSorted() {
        last = nil
        changes += 1
    }
}

extension LibraryModel {
    /// What the photos of a source can be sorted by.
    func sortKeys(for source: PhotoSource) -> [PhotoOrder.Key] {
        PhotoOrder.Key.allCases.filter { $0 != .album || hasOwnOrder(source) }
    }

    func order(of source: PhotoSource) -> PhotoOrder {
        if let order = orders[source], order.key != .album || hasOwnOrder(source) { return order }
        return startingOrder(of: source)
    }

    func setOrder(_ order: PhotoOrder, of source: PhotoSource) {
        orders[source] = order == startingOrder(of: source) ? nil : order
    }

    /// The groups in the order that the person chose.
    var similarGroups: [SimilarGroup] { state.similar.sorted(by: orders.similar) }

    /// The order in which `unsorted(in:)` has them.
    func startingOrder(of source: PhotoSource) -> PhotoOrder {
        if case .memory = source { return PhotoOrder(.taken, isAscending: true) }
        return hasOwnOrder(source) ? PhotoOrder(.album) : .newestFirst
    }

    /// Whether it's an album. A folder shows the photos of several.
    private func hasOwnOrder(_ source: PhotoSource) -> Bool {
        if case .album(let id) = source { index.albums[id]?.kind == .album } else { false }
    }

    /// The photos as the source's screen shows them.
    func photos(in source: PhotoSource) -> [Photo] {
        let photos = unsorted(in: source), order = order(of: source)
        return order == startingOrder(of: source) ? photos : orders.sort(photos, by: order)
    }
}
