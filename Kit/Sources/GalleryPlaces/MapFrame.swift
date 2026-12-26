import Foundation
import GalleryModel

/// Where a part of the world goes in a picture of a map.
public struct MapFrame: Hashable, Sendable {
    /// The room at the edges where no photo should be.
    public struct Margins: Hashable, Sendable {
        public var top: Double
        public var bottom: Double
        /// Left and right.
        public var sides: Double

        public init(top: Double, bottom: Double, sides: Double) {
            self.top = top
            self.bottom = bottom
            self.sides = sides
        }
    }

    /// How large a degree of longitude can get, in points. Closer than that, a
    /// map often has no coast on it, and nobody could tell where it is.
    static let largestDegree = 20.0
    /// The least width of the whole world, in points. Any smaller, and few pins
    /// would cover whole continents.
    static let smallestWorld = 1200.0

    public let width: Double
    public let height: Double
    public let margins: Margins
    /// How wide the whole world is, in points.
    let world: Double
    /// The middle of the frame and its upper edge, on a map of the whole world from 0 to 1.
    private let x: Double
    private let top: Double

    /// As close to the area as the margins let it. When the area is larger than
    /// the frame can show, some of it is missing at the edges.
    public init(_ area: MapArea, width: Double, height: Double, margins: Margins) {
        self.width = width
        self.height = height
        self.margins = margins
        let north = Mercator.y(area.center.latitude + area.height / 2)
        let south = Mercator.y(area.center.latitude - area.height / 2)
        let room = (width: max(1, width - 2 * margins.sides), height: max(1, height - margins.top - margins.bottom))
        // The world fills the frame without showing twice.
        let least = max(width, height, Self.smallestWorld)
        world = max(least, min(Self.largestDegree * 360, room.width * 360 / area.width, room.height / (south - north)))
        x = (area.center.longitude + 180) / 360
        top = min(max(0, (north + south) / 2 - (margins.top + room.height / 2) / world), 1 - height / world)
    }

    public func point(_ place: Place) -> CGPoint {
        // On the side that's closer to the middle.
        let away = MapArea.turned(place.longitude - (x * 360 - 180)) / 360
        return CGPoint(x: width / 2 + away * world, y: (Mercator.y(place.latitude) - top) * world)
    }

    /// Whether the place is inside the margins.
    public func hasRoom(for place: Place) -> Bool {
        let point = point(place)
        // Places at the edge of the area are on the line, more or less.
        return point.x > margins.sides - 0.5 && point.x < width - margins.sides + 0.5
            && point.y > margins.top - 0.5 && point.y < height - margins.bottom + 0.5
    }

    /// For a point on a map of the whole world from 0 to 1.
    func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: width / 2 + (x - self.x) * world, y: (y - top) * world)
    }
}

/// The projection of web maps, which end at 85 degrees. The world is from 0 to
/// 1 on them, with north at 0.
enum Mercator {
    static func y(_ latitude: Double) -> Double {
        let sine = sin(min(85.05, max(-85.05, latitude)) * .pi / 180)
        return 0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)
    }

    static func latitude(_ y: Double) -> Double { atan(sinh((0.5 - y) * 2 * .pi)) * 180 / .pi }
}
