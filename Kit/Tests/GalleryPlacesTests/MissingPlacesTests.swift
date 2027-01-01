import Foundation
import GalleryModel
@testable import GalleryPlaces
import Testing

let grainau = Place(latitude: 47.4565, longitude: 10.9919)
let munich = Place(latitude: 48.1374, longitude: 11.5755)

/// - Parameter hours: since the morning of June 1, 2010.
func photo(
    _ id: String, _ hours: Double?, offset: Int = 7200, at place: Place? = nil, origin: PlaceOrigin = .file, camera: String? = "Canon", name: String? = nil
) -> Photo {
    let start = Date(timeIntervalSince1970: 1_275_379_200)
    return Photo(
        id: id, name: name ?? "\(id).jpg", width: 1, height: 1, camera: camera, added: start,
        taken: hours.map { CaptureDate(date: start + $0 * 3600 - Double(offset), offset: offset) }, place: place, placeOrigin: origin)
}

func phone(_ id: String, _ hours: Double, at place: Place = grainau) -> Photo { photo(id, hours, at: place, camera: "iPhone 4") }

private func album(_ name: String, _ photos: [String], kind: Album.Kind = .album) -> Album { Album(id: "album:\(name)", name: name, kind: kind, order: "a", photos: photos) }

@Suite struct MissingPlacesTests {
    // MARK: Copies

    @Test func aPhotoFromTheSameHourGivesItsPlace() {
        let found = MissingPlaces([photo("a", 0.5), photo("b", 1.5), phone("p", 0)], albums: [])
        #expect(found.certain == ["a"])
        #expect(found.groups.map(\.photos) == [["a", "b"]])
        #expect(found.groups[0].suggestion == .init(place: grainau, reasons: [.photos(["p"])]))
        #expect(found.places(of: found.groups[0]) == ["a": grainau, "b": grainau])
    }

    /// The group has one suggestion, but each photo gets its own place.
    @Test func eachPhotoGetsThePlaceNextToIt() {
        let garmisch = Place(latitude: 47.4917, longitude: 11.0955)
        let found = MissingPlaces([phone("p", 0), photo("a", 0.1), photo("b", 0.2), phone("q", 5, at: garmisch), photo("c", 5.1)], albums: [])
        #expect(found.groups.count == 1 && found.groups[0].suggestion?.place == grainau && found.groups[0].suggestion?.others == [garmisch])
        #expect(found.places(of: found.groups[0]) == ["a": grainau, "b": grainau, "c": garmisch])
    }

    @Test func twoPhotosFromOnePlaceVouchForTheDayBetweenThem() {
        let found = MissingPlaces([phone("p", 0), photo("a", 10), phone("q", 20)], albums: [])
        #expect(found.certain == ["a"])
        // The way from one place to another could be anywhere.
        let moved = MissingPlaces([phone("p", 0), photo("a", 0.5), phone("q", 3, at: munich)], albums: [])
        #expect(moved.certain.isEmpty && moved.groups[0].suggestion == nil)
    }

    /// An old camera doesn't know its time zone, and the import reads its clock as UTC.
    @Test func clocksAreComparedAndNotMoments() {
        let found = MissingPlaces([photo("a", 0.5, offset: 0), phone("p", 0)], albums: [])
        #expect(found.certain == ["a"])
    }

    @Test func onlyPlacesFromFilesAreCopied() {
        let found = MissingPlaces([photo("a", 0.5), photo("b", 0, at: grainau, origin: .person)], albums: [])
        #expect(found.certain.isEmpty && found.groups[0].suggestion == nil)
    }

    @Test func aPlaceThatThePersonTookAwayStaysAway() {
        let found = MissingPlaces([photo("a", 0.5, origin: .removed), phone("p", 0)], albums: [album("Grainau", ["a"])])
        #expect(found.certain.isEmpty)
        #expect(found.groups.count == 1 && found.groups[0].suggestion == nil)
        // It isn't in the suggestion for the others from that day either.
        let others = MissingPlaces([photo("a", 2, origin: .removed), photo("b", 2), photo("c", nil, origin: .removed), photo("d", nil), phone("p", 0)], albums: [])
        #expect(others.suggested.map(\.photos) == [["b"]] && Set(others.unknown.map(\.photos)) == [["a"], ["c"], ["d"]])
    }

    /// Without a camera, it can be from someone else.
    @Test func aPictureFromAMessageIsOnlySuggested() {
        let found = MissingPlaces([photo("a", 0.5, camera: nil), phone("p", 0)], albums: [])
        #expect(found.certain.isEmpty && found.suggested.map(\.id) == ["a"])
    }

    @Test func screenshotsAndDeletedPhotosAreLeftOut() {
        var gone = photo("gone", 0.5)
        gone.trashed = .now
        var hidden = photo("hidden", 5)
        hidden.isHidden = true
        let found = MissingPlaces([photo("a", 0.5, camera: nil, name: "IMG_1.PNG"), gone, hidden, phone("p", 0)], albums: [])
        #expect(found.certain.isEmpty && found.groups.isEmpty)
    }

    // MARK: Groups

    @Test func aDayWithoutPhotosStartsAGroup() {
        let found = MissingPlaces([photo("a", 0), photo("b", 10), photo("c", 26), photo("d", 60)], albums: [])
        #expect(found.groups.map(\.photos) == [["a", "b", "c"], ["d"]])
        #expect(found.groups[0].days.map(\.photos) == [["a", "b"], ["c"]])
        #expect(found.groups[0].dates == PhotoDates(PhotoDay(2010, 6, 1), PhotoDay(2010, 6, 2)))
        #expect(found.unknown.count == 2)
    }

    /// The person gives some days their place. The rest stays together.
    @Test func daysThatThePersonPlacedHoldAGroupTogether() {
        let found = MissingPlaces([photo("a", 0), photo("b", 24, at: munich, origin: .person), photo("c", 47)], albums: [])
        #expect(found.groups.map(\.photos) == [["a", "c"]])
    }

    @Test func daysInDifferentAreasAreDifferentGroups() {
        let found = MissingPlaces(
            [phone("p", 0), photo("a", 2), photo("b", 2.1), photo("c", 26), photo("d", 26.1), phone("q", 24, at: munich)], albums: [])
        #expect(found.groups.map(\.photos) == [["a", "b"], ["c", "d"]])
        #expect(found.groups.map(\.suggestion?.place) == [grainau, munich])
    }

    @Test func photosWithoutADateGoByTheirAlbum() {
        let found = MissingPlaces([photo("a", nil), photo("b", nil), photo("c", nil)], albums: [album("Siena", ["a", "b"])])
        #expect(found.groups.map(\.photos) == [["a", "b"], ["c"]])
        #expect(found.groups[0].dates == nil && found.groups[0].album == "album:Siena")
        #expect(found.groups[0].suggestion?.reasons == [.album("album:Siena")])
    }

    @Test func whatGotAPlaceIsInGroupsToo() {
        let found = MissingPlaces([photo("a", 0.5, at: munich, origin: .person), photo("b", 0.6, at: munich, origin: .person), phone("p", 0)], albums: [])
        #expect(found.groups.isEmpty && found.certain.isEmpty)
        #expect(found.placed.map(\.photos) == [["a", "b"]] && found.placed[0].suggestion == .init(place: munich, reasons: []))
    }

    // MARK: Names

    @Test func anAlbumNamesATown() throws {
        let photos = [photo("a", 0), photo("b", 1), photo("c", 2)]
        let found = MissingPlaces(photos, albums: [album("Best of", ["a", "b", "c", "x"]), album("Siena 2007", ["a", "b"]), album("Hamburg", ["c"])])
        let suggestion = try #require(found.groups[0].suggestion)
        #expect(PlaceNames.shared.name(of: suggestion.place)?.hasPrefix("Siena") == true)
        #expect(suggestion.reasons == [.album("album:Siena 2007")])
        #expect(found.groups[0].album == "album:Siena 2007")
    }

    @Test func filesNameATown() throws {
        let names = ["Kopenhagen 001.jpg", "Kopenhagen 002.jpg", "Kopenhagen (3).JPG", "DSCN0004.JPG"]
        let photos = names.enumerated().map { photo("\($0)", Double($0), name: $1) }
        let suggestion = try #require(MissingPlaces(photos, albums: []).groups[0].suggestion)
        #expect(PlaceNames.shared.name(of: suggestion.place)?.hasPrefix("Copenhagen") == true)
        #expect(suggestion.reasons == [.names("Kopenhagen")])
    }

    @Test func photosFromTheSameDaysCountMoreThanAName() {
        let photos = [photo("a", 3), photo("b", 4), phone("p", 0)]
        #expect(MissingPlaces(photos, albums: [album("Hamburg", ["a", "b"])]).groups[0].suggestion?.reasons == [.photos(["p"])])
        let same = MissingPlaces(photos, albums: [album("Garmisch-Partenkirchen", ["a", "b"])]).groups[0].suggestion
        #expect(same?.reasons == [.photos(["p"]), .album("album:Garmisch-Partenkirchen")] && same?.place == grainau)
    }

    /// Names that cameras and people give to anything.
    @Test func usualNamesAreNoTowns() {
        let names: Set<String> = [
            "DSCN", "DSCF", "PICT", "IMGP", "CIMG", "SANY", "Photo", "Foto", "Bild", "Image", "Scan", "Trip", "Family", "Familie", "Party", "Birthday", "Geburtstag", "Hochzeit",
            "Wedding", "Christmas", "Weihnachten", "Sommer", "Summer", "Winter", "Garten", "Garden", "Urlaub", "Holiday", "Kamera", "Camera", "Various", "Verschiedenes", "",
        ]
        let hints = NameHints(names, known: Visited([]), towns: PlaceNames.shared.towns(called:))
        let found = names.compactMap { hints[$0]?.town.town }
        #expect(found == [])
    }

    @Test func aSmallTownCountsWhereThereAreOtherPhotos() {
        let texts: Set<String> = ["Eine Woche in Grainau", "Grainau", "Hamburg im Regen"]
        func hints(_ known: [Place]) -> NameHints { NameHints(texts, known: Visited(known), towns: PlaceNames.shared.towns(called:)) }
        let elsewhere = hints([munich])
        #expect(texts.allSatisfy { elsewhere[$0] == nil })
        let known = hints([Place(latitude: 47.49, longitude: 11.05), Place(latitude: 53.55, longitude: 10)])
        #expect(known["Eine Woche in Grainau"]?.town.town == "Grainau" && known["Grainau"]?.town.town == "Grainau")
        #expect(known["Hamburg im Regen"]?.town.town == "Hamburg")
    }

    @Test func aLargeLibraryIsQuick() {
        let photos = (0..<20_000).map { photo("\($0)", Double($0) * 1.7, name: "Trip \($0 % 300) 001.jpg") } + (0..<20_000).map { phone("p\($0)", Double($0) * 3.1) }
        let start = ContinuousClock.now
        let found = MissingPlaces(photos, albums: [])
        #expect(found.groups.reduce(0) { $0 + $1.count } == 20_000)
        #expect(ContinuousClock.now - start < .seconds(10))
    }
}

@Suite struct TownSearchTests {
    @Test func largeTownsComeFirst() throws {
        let search = try #require(PlaceNames.shared.search())
        #expect(search.towns(startingWith: "hambu").first?.town.town == "Hamburg")
        #expect(search.towns(startingWith: "münch").first?.town.town == "Munich")
        #expect(search.towns(startingWith: "sien").first?.town.town == "Siena")
        #expect(search.towns(startingWith: "wien").first?.town.town == "Vienna")
        #expect(search.towns(startingWith: "KOLN").first?.town.town == "Köln")
        #expect(search.towns(startingWith: "grainau").first?.town.countryCode == "DE")
        #expect(search.towns(startingWith: "  ").isEmpty && search.towns(startingWith: "xqzz").isEmpty)
        #expect(search.towns(startingWith: "san", limit: 5).count == 5)
    }

    @Test func aFoundTownIsWhereItsNameSays() throws {
        let town = try #require(PlaceNames.shared.search()?.towns(startingWith: "copenhagen").first)
        #expect(PlaceNames.shared.town(at: town.place) == town.town)
    }

    @Test func plainNames() {
        #expect(TownSearch.plain("Garmisch-Partenkirchen, 2007") == "garmisch partenkirchen")
        #expect(TownSearch.plain(" São  Paulo") == "sao paulo")
    }
}
