import Foundation
import GalleryModel
@testable import GalleryPlaces
import Testing

@Suite struct PlaceNamesTests {
    private func town(_ latitude: Double, _ longitude: Double) throws -> Towns.Town? {
        let file = try #require(Bundle.module.url(forResource: "towns", withExtension: "bin", subdirectory: "Towns"))
        return try #require(Towns(Data(contentsOf: file))).nearest(to: Place(latitude: latitude, longitude: longitude))?.town
    }

    @Test(arguments: [
        (52.4986, 13.3910, "Berlin", "DE"),  // Kreuzberg, a district with an entry of its own
        (48.8606, 2.3376, "Paris", "FR"),
        (51.5007, -0.1246, "London", "GB"),
        (52.3989, 13.0657, "Potsdam", "DE"),  // next to Berlin
        (47.4565, 10.9919, "Grainau", "DE"),
        (46.0207, 7.7491, "Zermatt", "CH"),
        (43.6591, -70.2568, "Portland, ME", "US"),
        (-36.8485, 174.7633, "Auckland", "NZ"),
    ]) func names(_ latitude: Double, _ longitude: Double, _ name: String, _ country: String) throws {
        let town = try #require(try town(latitude, longitude))
        #expect(town.name == name && town.country == country)
    }

    @Test(arguments: [
        (50.9413, 6.9583, "Köln", ["Koln", "Cologne", "Colonia"]),
        (48.1374, 11.5755, "Munich", ["München", "Monaco di Baviera"]),
        (52.0705, 4.3007, "The Hague", ["Den Haag"]),
    ]) func aSearchFindsNamesInOtherLanguages(_ latitude: Double, _ longitude: Double, _ name: String, _ others: [String]) throws {
        let place = Place(latitude: latitude, longitude: longitude)
        #expect(PlaceNames.shared.name(of: place)?.hasPrefix(name) == true)
        let text = try #require(PlaceNames.shared.searchText(for: place))
        for other in [name] + others { #expect(text.range(of: other, options: [.caseInsensitive, .diacriticInsensitive]) != nil) }
    }

    @Test func nothingIsAroundAtSeaOrAtThePoles() throws {
        for (latitude, longitude) in [(40.0, -40.0), (90, 0), (-90, 180), (0, -180), (95, 10), (.nan, 0)] { #expect(try town(latitude, longitude) == nil) }
    }

    @Test func looksAcrossTheDateLine() throws {
        func bytes(_ number: some FixedWidthInteger) -> Data { withUnsafeBytes(of: number.littleEndian) { Data($0) } }
        // One town on the equator, at 179.9 degrees east.
        let cell = 90 * 360 + 359
        var list = Data("TWN1".utf8) + bytes(UInt32(1))
        for number in 0...64800 { list += bytes(UInt32(number <= cell ? 0 : 1)) }
        list += bytes(Int32(0)) + bytes(Int32(17_990_000)) + bytes(UInt16(10)) + Data("FJ".utf8) + bytes(UInt32(0)) + Data("East\0".utf8)
        let towns = try #require(Towns(list)), found = try #require(towns.nearest(to: Place(latitude: 0, longitude: -179.9)))
        #expect(found.town == Towns.Town(name: "East", country: "FJ") && abs(found.distance - 21.2) < 0.2)
    }

    @Test func saysWhenItsOnlyNear() {
        #expect(PlaceNames.shared.name(of: Place(latitude: 47.4761, longitude: 11.0240))?.hasPrefix("Grainau, ") == true)
        // The top of the Zugspitze.
        #expect(PlaceNames.shared.name(of: Place(latitude: 47.4211, longitude: 10.9853))?.hasPrefix("Near ") == true)
        #expect(PlaceNames(nil).name(of: Place(latitude: 0, longitude: 0)) == nil)
    }

    @Test func aDamagedListGivesNoNames() {
        #expect(Towns(Data()) == nil && Towns(Data("TWN1".utf8)) == nil && Towns(Data(count: 400_000)) == nil)
    }
}
