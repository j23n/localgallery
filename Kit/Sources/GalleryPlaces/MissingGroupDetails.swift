import Foundation
import GalleryModel

/// A photo that says itself where it was taken.
public struct LocatedPhoto: Identifiable, Hashable, Sendable {
    public var id: EntityID
    /// What the camera's clock showed, in seconds since 1970 as if it were in UTC.
    public var time: Double
    public var place: Place
}

/// A group of ``MissingPlaces`` photo by photo: where each one would be, in the
/// parts of each day, and next to the photos that say so.
///
/// A camera's clock can be off. With a correction for it, every photo finds
/// its place again.
public struct MissingGroupDetails: Equatable, Sendable {
    public struct Shot: Identifiable, Hashable, Sendable {
        public var id: EntityID
        /// As in ``LocatedPhoto``, with the correction. Nil when nobody knows.
        public var time: Double?
        /// Nil when there's no suggestion for it.
        public var place: Place?
        /// The photo that the place is from, and how many seconds are between the two.
        public var source: EntityID?
        public var gap: Double?
    }

    /// Photos that were taken in one place, without a longer pause.
    public struct Part: Identifiable, Hashable, Sendable {
        public var shots: [Shot]
        public var place: Place?
        public var id: EntityID { shots.first?.id ?? "" }
        public var photos: [EntityID] { shots.map(\.id) }
        /// The most seconds from one of its photos to where its place is from.
        public var gap: Double? { shots.compactMap(\.gap).max() }
    }

    public struct Day: Identifiable, Hashable, Sendable {
        /// Nil for photos without a date.
        public var day: PhotoDay?
        public var parts: [Part]
        public var id: String { day.map { "\($0.year)-\($0.month)-\($0.day)" } ?? "" }
        public var shots: [Shot] { parts.flatMap(\.shots) }
        public var photos: [EntityID] { shots.map(\.id) }
        /// Each place once, in the order of the day.
        public var places: [Place] {
            parts.compactMap(\.place).reduce(into: []) { all, place in
                if !all.contains(where: { MissingGroupDetails.isSame($0, place) }) { all.append(place) }
            }
        }
    }

    public private(set) var days: [Day] = []
    private var located = MissingPlaces.Located([])

    /// - Parameter clocks: how many seconds to add to the times of a camera, by
    ///   its name, or by an empty text for photos that don't name theirs.
    public init(_ group: MissingPlaces.Group, in found: MissingPlaces, photos: [EntityID: Photo], clocks: [String: Double] = [:]) {
        located = found.located
        let own = found.places(of: group), isMoved = clocks.values.contains { $0 != 0 }
        // An album's name holds for any clock, and other photos don't.
        let isFromPhotos = if case .photos = group.suggestion?.reasons.first { true } else { false }
        var shots = group.photos.map { id -> Shot in
            guard let photo = photos[id], let clock = photo.clock else { return Shot(id: id, place: own[id]) }
            let time = clock + (clocks[photo.camera ?? ""] ?? 0)
            if photo.placeOrigin == .removed { return Shot(id: id, time: time) }
            let near = located.near(time)
            if let place = photo.place {
                // The person may have said something else.
                let source = near.flatMap { $0.place.kilometers(to: place) < MissingPlaces.area ? $0 : nil }
                return Shot(id: id, time: time, place: place, source: source?.photo, gap: source?.gap)
            }
            let place = near?.place ?? (isMoved && isFromPhotos ? nil : own[id])
            return Shot(id: id, time: time, place: place, source: near?.photo, gap: near?.gap)
        }
        if isMoved, isFromPhotos, let most = Self.most(shots.compactMap(\.place)) {
            for index in shots.indices where shots[index].place == nil && photos[shots[index].id]?.placeOrigin != .removed { shots[index].place = most }
        }
        shots.sort { ($0.time ?? .infinity, $0.id) < ($1.time ?? .infinity, $1.id) }
        var last: Int?
        for shot in shots {
            let day = shot.time.map { Int(($0 / 86_400).rounded(.down)) }
            if days.isEmpty || day != last {
                days.append(Day(day: shot.time.map { PhotoDay(Date(timeIntervalSince1970: $0), in: .gmt) }, parts: []))
                days[days.count - 1].parts = [Part(shots: [])]
            }
            days[days.count - 1].parts[0].shots.append(shot)
            last = day
        }
        for index in days.indices { days[index].parts = Self.parts(days[index].shots) }
    }

    public var places: [EntityID: Place] {
        days.reduce(into: [:]) { all, day in for shot in day.shots { all[shot.id] = shot.place } }
    }

    // MARK: Parts

    /// The most parts that pauses make of a day. Otherwise a day with few photos
    /// would have one for each.
    private static let mostPauses = 5

    private static func parts(_ shots: [Shot]) -> [Part] {
        func pause(before index: Int) -> Double { (shots[index].time ?? 0) - (shots[index - 1].time ?? 0) }
        let pauses = Set(shots.indices.dropFirst().filter { pause(before: $0) > MissingPlaces.hour }
            .sorted { (pause(before: $1), $0) < (pause(before: $0), $1) }.prefix(mostPauses))
        var parts: [Part] = []
        for (index, shot) in shots.enumerated() {
            let isElsewhere = if let place = shot.place, let area = parts.last?.place { !isSame(place, area) } else { shot.place != parts.last?.place }
            if parts.isEmpty || pauses.contains(index) || isElsewhere {
                parts.append(Part(shots: [shot], place: shot.place))
            } else {
                parts[parts.count - 1].shots.append(shot)
            }
        }
        return parts
    }

    /// Whether two places have one name for the person.
    static func isSame(_ a: Place, _ b: Place) -> Bool {
        if a == b || a.kilometers(to: b) < 2 { return true }
        guard let town = PlaceNames.shared.town(at: a) else { return false }
        return town == PlaceNames.shared.town(at: b)
    }

    private static func most(_ places: [Place]) -> Place? {
        Dictionary(places.map { ($0, 1) }, uniquingKeysWith: +).max { ($0.value, $1.key.latitude, $1.key.longitude) < ($1.value, $0.key.latitude, $0.key.longitude) }?.key
    }

    // MARK: The timeline

    /// The photos of one day on a line, with those that say where they were taken.
    public struct Timeline: Equatable, Sendable {
        public struct Band: Hashable, Sendable {
            public var start: Double
            public var end: Double
            public var place: Place
        }

        /// Whole hours, in seconds as in ``LocatedPhoto``.
        public var start: Double
        public var end: Double
        public var located: [LocatedPhoto]
        public var shots: [Shot]
        /// Where someone was, as far as the photos tell, from the start to the end.
        public var bands: [Band]

        /// Where a time is, from 0 at the start to 1 at the end.
        public func spot(_ time: Double) -> Double { (time - start) / (end - start) }

        /// The hours to write under it, at most `count` of them.
        public func hours(_ count: Int) -> [Double] {
            let hour = MissingPlaces.hour, steps = [1, 2, 3, 4, 6, 12, 24, 48].map { $0 * hour }
            let step = steps.first { (end - start) / $0 < Double(count) } ?? 96 * hour
            return Array(stride(from: (start / step).rounded(.up) * step, through: end, by: step))
        }

        /// As many of the photos as there's room for next to each other.
        public func spread(_ count: Int) -> [Shot] {
            var last = -1
            return shots.filter { shot in
                let place = Int(spot(shot.time ?? start) * Double(count))
                defer { last = place }
                return place != last
            }
        }
    }

    /// The photos with a place from around a day, to compare its photos with. Those
    /// that `isShown` says no to are left out.
    public func located(around day: Day, isShown: (EntityID) -> Bool) -> [LocatedPhoto] {
        let times = day.shots.compactMap(\.time)
        guard let first = times.first, let last = times.last else { return [] }
        let start = (first / 86_400).rounded(.down) * 86_400, end = ((last / 86_400).rounded(.down) + 1) * 86_400
        let same = located.between(start, end).filter { isShown($0.id) }
        if !same.isEmpty { return same }
        // The nearest ones are from another day.
        let others = (located.around(first) + located.around(last)).filter { isShown($0.id) && abs($0.time - first) < 72 * MissingPlaces.hour }
        return Set(others).sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }

    /// Nil when no photo from around that day says where it was taken.
    public func timeline(of day: Day, isShown: (EntityID) -> Bool) -> Timeline? {
        let known = located(around: day, isShown: isShown), shots = day.shots.filter { $0.time != nil }, hour = MissingPlaces.hour
        let times = (shots.compactMap(\.time) + known.map(\.time)).sorted()
        guard !known.isEmpty, !shots.isEmpty, let first = times.first, let last = times.last else { return nil }
        var start = (first / hour).rounded(.down) * hour, end = (last / hour).rounded(.down) * hour + hour
        // A few minutes would look like a whole day.
        while end - start < 6 * hour { (start, end) = (start - hour, end + hour) }

        // Only the photos with a place tell it. The others got theirs from them.
        var bands: [Timeline.Band] = [], time = start
        for photo in known {
            if let last = bands.last, !Self.isSame(last.place, photo.place) {
                let middle = (time + photo.time) / 2
                bands[bands.count - 1].end = middle
                bands.append(.init(start: middle, end: end, place: photo.place))
            } else if bands.isEmpty {
                bands.append(.init(start: start, end: end, place: photo.place))
            }
            time = photo.time
        }
        return Timeline(start: start, end: end, located: known, shots: shots, bands: bands)
    }

    /// When the photos were taken by the corrected clock. They get the time zone
    /// of the photos next to them.
    public func times(_ photos: [EntityID: Photo], clocks: [String: Double]) -> [EntityID: CaptureDate] {
        days.reduce(into: [:]) { all, day in
            for shot in day.shots {
                guard let time = shot.time, let photo = photos[shot.id], let old = photo.taken, clocks[photo.camera ?? ""] ?? 0 != 0 else { continue }
                let offset = shot.source.flatMap { photos[$0]?.taken?.offset } ?? old.offset
                all[shot.id] = CaptureDate(date: Date(timeIntervalSince1970: time - Double(offset)), offset: offset)
            }
        }
    }
}
