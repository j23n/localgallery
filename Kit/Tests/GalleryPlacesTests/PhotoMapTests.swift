import Foundation
import GalleryModel
@testable import GalleryPlaces
import Testing

private func photos(_ places: [(Double, Double)]) -> [Photo] {
    places.enumerated().map { index, place in
        Photo(
            id: "\(index)", name: "", width: 1, height: 1, added: .distantPast,
            place: Place(latitude: place.0, longitude: place.1))
    }
}

private let world = MapArea(center: Place(latitude: 0, longitude: 0), height: 180, width: 360)

@Suite struct PhotoMapTests {
    @Test func photosComeApartAsTheMapZoomsIn() async {
        // Two in Grainau, one in Garmisch, one in Berlin.
        let map = PhotoMap(photos([(47.4565, 10.9919), (52.52, 13.405), (47.4565, 10.9919), (47.4917, 11.0955)]))
        #expect(await map.spots(level: 0, in: world).map(\.photos) == [["0", "1", "2", "3"]])
        #expect(await map.spots(level: 8, in: world).map(\.photos) == [["0", "2", "3"], ["1"]])
        #expect(await map.spots(level: 14, in: world).map(\.photos) == [["0", "2"], ["1"], ["3"]])
        // One place stays one spot however close the map gets.
        #expect(await map.spots(level: 24, in: world).count == 3)
        #expect(await map.spots(level: 99, in: world).count == 3)
    }

    @Test func aSpotIsWhereItsPhotosAre() async throws {
        let map = PhotoMap(photos([(-33.8568, 151.2153)]))
        let spot = try #require(await map.spots(level: 12, in: world).first)
        #expect(abs(spot.place.latitude + 33.8568) < 1e-6 && abs(spot.place.longitude - 151.2153) < 1e-6)
    }

    @Test func leavesOutWhatHasNoRealPlace() async {
        let nowhere = Photo(id: "x", name: "", width: 1, height: 1, added: .distantPast)
        let map = PhotoMap(photos([(0, 0), (.nan, 3), (95, 3), (10, 200)]) + [nowhere])
        #expect(await map.spots(level: 3, in: world).isEmpty)
    }

    @Test func noPhotoIsLostAndNoTwoSpotsAreClose() async {
        var random = SystemRandomNumberGenerator()
        // Dense around one place, and some everywhere.
        let all = photos(
            (0..<3000).map { index in
                index % 3 == 0
                    ? (.random(in: -85...85, using: &random), .random(in: -180...180, using: &random))
                    : (.random(in: 48...49, using: &random), .random(in: 11...12, using: &random))
            })
        let map = PhotoMap(all)
        for level in [0, 3, 6, 9, 12] {
            let spots = await map.spots(level: level)
            #expect(spots.flatMap(\.photos).sorted() == all.map(\.id).sorted())
            #expect(Set(spots.map(\.id)).count == spots.count)
            let points = spots.map { spot in
                let y = log(tan(.pi / 4 + spot.place.latitude * .pi / 360)) / (2 * .pi)
                return (x: spot.place.longitude / 360, y: y)
            }
            var least = Double.infinity
            for (index, a) in points.enumerated() {
                for b in points[..<index] { least = min(least, hypot(a.x - b.x, a.y - b.y)) }
            }
            #expect(least * Double(1 << level) > 0.999)
        }
    }

    @Test func anAreaHoldsAllPlaces() throws {
        #expect(MapArea(around: []) == nil)
        let one = try #require(MapArea(around: [Place(latitude: 47, longitude: 11)]))
        #expect(one == MapArea(center: Place(latitude: 47, longitude: 11), height: 0, width: 0))
        #expect(one.padded().width > 0 && one.padded().height > 0)

        let europe = try #require(MapArea(around: [Place(latitude: 40, longitude: -5), Place(latitude: 60, longitude: 25)]))
        #expect(europe == MapArea(center: Place(latitude: 50, longitude: 10), height: 20, width: 30))

        // Fiji and Samoa are neighbors across the date line.
        let pacific = [Place(latitude: -18, longitude: 178), Place(latitude: -14, longitude: -172)]
        let area = try #require(MapArea(around: pacific))
        #expect(area.width == 10 && area.center.longitude == -177)
        #expect(pacific.allSatisfy { area.contains($0) } && !area.contains(Place(latitude: -16, longitude: 170)))
    }

    @Test func aMapThatIsTooSmallShowsMostPlaces() throws {
        // San Francisco, Frankfurt, Sylt, Grainau and Cappadocia.
        let places = [(37.82, -122.48), (50.11, 8.68), (54.91, 8.31), (47.46, 10.99), (38.64, 34.83)].map {
            Place(latitude: $0.0, longitude: $0.1)
        }
        let all = try #require(MapArea(around: places))
        #expect(!MapArea(center: all.center, height: 90, width: 160).fits(all))
        #expect(MapArea(center: all.center, height: 90, width: 180).fits(all))
        let most = try #require(MapArea(aroundMost: places, height: 60, width: 60))
        #expect(most == MapArea(around: Array(places.dropFirst())))
        #expect(MapArea(aroundMost: [], height: 60, width: 60) == nil)

        // Across the date line.
        let pacific = [Place(latitude: -18, longitude: 178), Place(latitude: -14, longitude: -172), Place(latitude: 50, longitude: 0)]
        #expect(MapArea(aroundMost: pacific, height: 60, width: 60) == MapArea(around: Array(pacific.prefix(2))))
    }

    @Test func anAreaKnowsWhatIsInIt() {
        let area = MapArea(center: Place(latitude: 0, longitude: 179), height: 10, width: 20)
        #expect(area.widened().contains(area) && !area.contains(area.widened()))
        #expect(area.widened().contains(MapArea(center: Place(latitude: 1, longitude: -178), height: 10, width: 20)))
        #expect(!area.widened().contains(MapArea(center: Place(latitude: 0, longitude: -160), height: 10, width: 20)))
        #expect(world.widened().contains(MapArea(center: Place(latitude: 0, longitude: 90), height: 180, width: 360)))
    }

    @Test func aLevelShowsTheWorldTwiceAsLarge() {
        // The world is 1000 points wide on this map.
        #expect(world.level(points: 1000, distance: 70) == 3)
        let half = MapArea(center: world.center, height: 90, width: 180)
        #expect(half.level(points: 1000, distance: 70) == 4)
        #expect(MapArea(center: world.center, height: 0, width: 0).level(points: 1000, distance: 70) == 0)
        #expect(MapArea(center: world.center, height: 1e-9, width: 1e-9).level(points: 1000, distance: 70) == 24)
    }
}
