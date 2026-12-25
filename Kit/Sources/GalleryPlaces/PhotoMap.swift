import Foundation
import GalleryModel

/// Photos on a map that are too close together to show each on its own.
public struct PhotoSpot: Identifiable, Hashable, Sendable {
    public var place: Place
    /// In the order they came in, newest first. Never empty.
    public var photos: [EntityID]

    /// The newest photo, so that a spot stays the same one when the map zooms
    /// and others leave or join it.
    public var id: EntityID { photos[0] }

    public init(place: Place, photos: [EntityID]) {
        self.place = place
        self.photos = photos
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A part of the map, as MapKit describes one.
public struct MapArea: Hashable, Sendable {
    public var center: Place
    /// Degrees from the bottom to the top and from the left to the right.
    public var height: Double
    public var width: Double

    public init(center: Place, height: Double, width: Double) {
        self.center = center
        self.height = height
        self.width = width
    }

    /// The smallest area with all places, also across the date line. Nil without any.
    public init?(around places: [Place]) {
        let latitudes = places.map(\.latitude), longitudes = Set(places.map(\.longitude)).sorted()
        guard let south = latitudes.min(), let north = latitudes.max(), let west = longitudes.first, let east = longitudes.last
        else { return nil }
        // Everything but the widest gap between two neighbors.
        var gap = west + 360 - east, start = west
        for (a, b) in zip(longitudes, longitudes.dropFirst()) where b - a > gap { (gap, start) = (b - a, b) }
        self.init(
            center: Place(latitude: (south + north) / 2, longitude: Self.turned(start + (360 - gap) / 2)),
            height: north - south, width: 360 - gap)
    }

    /// Around as many of the places as fit into this height and width. Nil without any.
    public init?(aroundMost places: [Place], height: Double, width: Double) {
        struct Cell: Hashable {
            var row: Int
            var column: Int
        }
        // Counting in cells of 5 degrees is exact enough, and quick for a large library.
        let cells = Dictionary(grouping: places) {
            Cell(row: Int(($0.latitude / 5).rounded(.down)), column: Int(($0.longitude / 5).rounded(.down)))
        }
        let groups = cells.values.map { (place: $0[0], count: $0.count) }.sorted {
            ($0.place.latitude, $0.place.longitude) < ($1.place.latitude, $1.place.longitude)
        }
        var best: (area: MapArea, count: Int)?
        for group in groups {
            let area = MapArea(center: group.place, height: height, width: width)
            let count = groups.reduce(0) { $0 + (area.contains($1.place) ? $1.count : 0) }
            if count > best?.count ?? 0 { best = (area, count) }
        }
        guard let best else { return nil }
        self.init(around: places.filter(best.area.contains))
    }

    /// Whether an area of this one's size has room for the other, wherever that is.
    public func fits(_ other: MapArea) -> Bool { other.height * 1.1 <= height && other.width * 1.1 <= width }

    /// With room at the edges, and not closer than a few streets.
    public func padded() -> MapArea {
        MapArea(center: center, height: min(170, max(0.02, height * 1.3)), width: min(360, max(0.02, width * 1.3)))
    }

    /// With half as much again around it.
    public func widened() -> MapArea { MapArea(center: center, height: height * 1.5, width: min(360, width * 1.5)) }

    var corners: [Place] {
        [-0.5, 0.5].flatMap { up in
            [-0.5, 0.5].map { right in
                Place(latitude: center.latitude + up * height, longitude: center.longitude + right * width)
            }
        }
    }

    public func contains(_ place: Place) -> Bool {
        abs(place.latitude - center.latitude) <= height / 2
            && abs(Self.turned(place.longitude - center.longitude)) <= width / 2
    }

    /// Whether all of the other area is in it.
    public func contains(_ other: MapArea) -> Bool {
        abs(other.center.latitude - center.latitude) + other.height / 2 <= height / 2
            && (width >= 360 || abs(Self.turned(other.center.longitude - center.longitude)) + other.width / 2 <= width / 2)
    }

    /// How far the map is zoomed in, for `PhotoMap.spots`: each level shows
    /// everything twice as large as the one before.
    /// - Parameters:
    ///   - points: the width of the map on the screen.
    ///   - distance: the least distance between two spots there.
    public func level(points: Double, distance: Double) -> Int {
        guard width > 0, points > 0, distance > 0 else { return 0 }
        return min(PhotoMap.levels.upperBound, max(0, Int(log2(points / distance * 360 / width).rounded(.down))))
    }

    /// From -180 to 180 degrees.
    static func turned(_ longitude: Double) -> Double {
        let rest = (longitude + 180).truncatingRemainder(dividingBy: 360)
        return (rest < 0 ? rest + 360 : rest) - 180
    }
}

/// The photos of a library on a map. Those that would cover each other become
/// one spot, for each zoom level on its own.
public actor PhotoMap {
    public static let levels = 0...24

    private struct Point {
        /// On a map of the whole world, from 0 to 1.
        var x: Double
        var y: Double
        var photo: EntityID
    }

    private struct Cell: Hashable {
        var column: Int
        var row: Int
    }

    private struct Group {
        /// The middle of its points.
        var x = 0.0
        var y = 0.0
        /// Into `points`.
        var members: [Int] = []

        mutating func add(_ index: Int, _ x: Double, _ y: Double) {
            members.append(index)
            self.x += (x - self.x) / Double(members.count)
            self.y += (y - self.y) / Double(members.count)
        }
    }

    private let points: [Point]
    private var known: [Int: [PhotoSpot]] = [:]

    /// - Parameter photos: the ones a grid shows, newest first. Those without a place are left out.
    public init(_ photos: [Photo]) {
        points = photos.compactMap { photo in
            guard let place = photo.place, Self.isOnMap(place) else { return nil }
            return Point(x: (place.longitude + 180) / 360, y: Mercator.y(place.latitude), photo: photo.id)
        }
    }

    /// Whether it's a real place. Some cameras write two zeros when they don't know it.
    public static func isOnMap(_ place: Place) -> Bool {
        abs(place.latitude) <= 90 && abs(place.longitude) <= 180 && (place.latitude != 0 || place.longitude != 0)
    }

    /// The spots in a part of the map. At any level, two of them are at least
    /// `1 / 2^level` of the world's width apart.
    public func spots(level: Int, in area: MapArea) -> [PhotoSpot] { spots(level: level).filter { area.contains($0.place) } }

    /// The spots on a small map that doesn't move, with all photos if they fit
    /// on it, or else most of them. Nil without any.
    /// - Parameter distance: the least one between two spots, in points.
    public func overview(width: Double, height: Double, margins: MapFrame.Margins, distance: Double) -> Overview? {
        let places = points.map { Place(latitude: Mercator.latitude($0.y), longitude: $0.x * 360 - 180) }
        guard let area = MapArea(around: places) else { return nil }
        var frame = MapFrame(area, width: width, height: height, margins: margins)
        if !area.corners.allSatisfy(frame.hasRoom) {
            let degree = frame.world / 360
            // In the middle of Europe, a degree of latitude is half as much again.
            let most = MapArea(
                aroundMost: places, height: (height - margins.top - margins.bottom) / degree / 1.5,
                width: (width - 2 * margins.sides) / degree)
            if let most { frame = MapFrame(most, width: width, height: height, margins: margins) }
        }
        let level = Int(log2(frame.world / distance).rounded(.down))
        return Overview(frame: frame, spots: spots(level: level).filter { frame.hasRoom(for: $0.place) })
    }

    public struct Overview: Sendable {
        public var frame: MapFrame
        public var spots: [PhotoSpot]
    }

    /// All of them, those with the most photos first. They don't depend on the
    /// part that shows, so none changes while the map moves.
    func spots(level: Int) -> [PhotoSpot] {
        if let spots = known[level] { return spots }
        let scale = Double(1 << min(Self.levels.upperBound, max(0, level)))
        var cells: [Cell: Group] = [:]
        for (index, point) in points.enumerated() {
            let x = point.x * scale, y = point.y * scale
            let cell = Cell(column: Int(x.rounded(.down)), row: Int(y.rounded(.down)))
            cells[cell, default: Group()].add(index, x, y)
        }

        // Photos on both sides of a cell's edge are close too, so the largest
        // groups take in those next to them. A group two cells away is far enough.
        let order = cells.sorted { ($1.value.members.count, $0.value.members[0]) < ($0.value.members.count, $1.value.members[0]) }
        var spots: [PhotoSpot] = []
        for (cell, group) in order where cells[cell] != nil {
            cells[cell] = nil
            var members = group.members
            for row in cell.row - 1...cell.row + 1 {
                for column in cell.column - 1...cell.column + 1 {
                    let near = Cell(column: column, row: row)
                    guard let other = cells[near], hypot(other.x - group.x, other.y - group.y) < 1 else { continue }
                    members += other.members
                    cells[near] = nil
                }
            }
            let place = Place(latitude: Mercator.latitude(group.y / scale), longitude: group.x / scale * 360 - 180)
            spots.append(PhotoSpot(place: place, photos: members.sorted().map { points[$0].photo }))
        }
        known[level] = spots
        return spots
    }
}
