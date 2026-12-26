import Foundation
import GalleryModel
@testable import GalleryPlaces
import Testing

private let margins = MapFrame.Margins(top: 44, bottom: 120, sides: 44)

private func map(_ places: [(Double, Double)]) -> PhotoMap {
    PhotoMap(
        places.enumerated().map { index, place in
            Photo(
                id: "\(index)", name: "", width: 1, height: 1, added: .distantPast,
                place: Place(latitude: place.0, longitude: place.1))
        })
}

@Suite struct MapFrameTests {
    @Test func allPhotosFitWhenThereIsRoom() async throws {
        // San Francisco, New York, Lisbon, Kampen, Grainau and Tokyo.
        let places = [(37.8, -122.4), (40.7, -74), (38.7, -9.1), (54.9, 8.3), (47.45, 11), (35.7, 139.7)]
        let overview = try #require(await map(places).overview(width: 1012, height: 340, margins: margins, distance: 72))
        #expect(overview.spots.flatMap(\.photos).sorted() == places.indices.map { "\($0)" })
        for spot in overview.spots { #expect(overview.frame.hasRoom(for: spot.place)) }
        let points = overview.spots.map { overview.frame.point($0.place) }
        for (index, a) in points.enumerated() {
            for b in points[..<index] { #expect(hypot(a.x - b.x, a.y - b.y) >= 72) }
        }
        // West is left and north is up.
        let frame = overview.frame
        let west = frame.point(Place(latitude: 37.8, longitude: -122.4)), north = frame.point(Place(latitude: 54.9, longitude: 8.3))
        #expect(west.x < north.x && north.y < west.y)
    }

    @Test func aSmallMapShowsWhereMostPhotosAre() async throws {
        // Cape Town and Sydney are too far south for a low map with Norway on it.
        let places = [(69.6, 18.9), (59.9, 10.7), (52.5, 13.4), (48.1, 11.6), (-33.9, 18.4), (-33.9, 151.2)]
        let overview = try #require(await map(places).overview(width: 1012, height: 340, margins: margins, distance: 72))
        let shown = Set(overview.spots.flatMap(\.photos))
        #expect(shown.isSuperset(of: ["1", "2", "3"]) && !shown.contains("4") && !shown.contains("5"))
    }

    @Test func aNarrowMapShowsOneContinent() async throws {
        // San Francisco, Frankfurt, Grainau and Cappadocia.
        let places = [(37.8, -122.4), (50.1, 8.7), (47.45, 11), (38.64, 34.83)]
        let overview = try #require(await map(places).overview(width: 390, height: 340, margins: margins, distance: 72))
        #expect(Set(overview.spots.flatMap(\.photos)) == ["1", "2", "3"])
    }

    @Test func onePlaceIsInTheMiddle() async throws {
        let overview = try #require(await map([(47.4565, 10.9919)]).overview(width: 390, height: 340, margins: margins, distance: 72))
        let point = overview.frame.point(Place(latitude: 47.4565, longitude: 10.9919))
        #expect(abs(point.x - 195) < 0.01 && abs(point.y - 132) < 0.01)
        #expect(overview.frame.world == MapFrame.largestDegree * 360)
        #expect(await map([]).overview(width: 390, height: 340, margins: margins, distance: 72) == nil)
    }

    @Test func photosOnBothSidesOfTheDateLineAreClose() async throws {
        let overview = try #require(
            await map([(-18, 178), (-14, -172)]).overview(width: 390, height: 340, margins: margins, distance: 72))
        #expect(overview.spots.count == 2)
        let west = overview.frame.point(Place(latitude: -18, longitude: 178)), east = overview.frame.point(Place(latitude: -14, longitude: -172))
        #expect(east.x > west.x && east.x - west.x < 303)
    }

    @Test func theOutlinesAreWhereThePlacesAre() throws {
        let germany = MapArea(center: Place(latitude: 51.2, longitude: 10.4), height: 8, width: 9)
        let frame = MapFrame(germany, width: 1012, height: 340, margins: margins)
        let lines = WorldOutline.shared.lines(in: frame)
        #expect(lines.contains { holds($0, frame.point(Place(latitude: 51.2, longitude: 10.4))) })
        // The North Sea.
        #expect(!lines.contains { holds($0, frame.point(Place(latitude: 55.5, longitude: 4))) })
        for line in lines { #expect(line.allSatisfy { (-41...1053).contains($0.x) && (-41...381).contains($0.y) }) }
    }

    @Test func theDateLineIsNoBorder() {
        let east = MapFrame(
            MapArea(center: Place(latitude: 67, longitude: 180), height: 4, width: 16), width: 390, height: 340, margins: margins)
        let lines = WorldOutline.shared.lines(in: east)
        let places = [178.0, -178].map { east.point(Place(latitude: 67.5, longitude: $0)) }
        #expect(lines.contains { line in places.allSatisfy { holds(line, $0) } })
    }

    @Test func withoutOutlinesThereIsOnlySea() {
        let area = MapArea(center: Place(latitude: 0, longitude: 0), height: 100, width: 300)
        #expect(WorldOutline(nil).lines(in: MapFrame(area, width: 390, height: 340, margins: margins)).isEmpty)
    }

    /// Whether the point is inside a closed line.
    private func holds(_ line: [CGPoint], _ point: CGPoint) -> Bool {
        zip(line, line.dropFirst() + line.prefix(1)).reduce(false) { isInside, edge in
            let (a, b) = edge
            guard (a.y > point.y) != (b.y > point.y) else { return isInside }
            return point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x ? !isInside : isInside
        }
    }
}
