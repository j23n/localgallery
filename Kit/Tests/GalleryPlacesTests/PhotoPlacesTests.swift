import Foundation
import GalleryModel
import GalleryPlaces
import Testing

private func photo(
    _ id: String, _ town: Int? = nil, people: [EntityID] = [], isFavorite: Bool = false
) -> Photo {
    // The latitude says which town it is.
    Photo(
        id: id, name: id, width: 1, height: 1, added: .distantPast,
        place: town.map { Place(latitude: Double($0), longitude: 0) }, isFavorite: isFavorite, people: people)
}

@Suite struct PhotoPlacesTests {
    private let towns = [
        1: TownName(town: "Neustadt", country: "Germany", countryCode: "DE", number: 1),
        2: TownName(town: "Neustadt", country: "Germany", countryCode: "DE", number: 2),
        3: TownName(town: "Paris", country: "France", countryCode: "FR", number: 3),
        4: TownName(town: "Pristina", country: nil, countryCode: "XK", number: 4),
    ]

    private func places(_ photos: [Photo], unwanted: Set<EntityID> = []) -> PhotoPlaces {
        PhotoPlaces(photos, unwanted: unwanted) { towns[Int($0.latitude)] }
    }

    @Test func sortsPhotosByTownAndCountry() throws {
        let places = places([
            photo("a", 3), photo("b", 1), photo("c"), photo("d", 2), photo("e", 3), photo("f", 3), photo("g", 9), photo("h", 1), photo("i", 2),
            photo("j", 1), photo("k", 4),
        ])
        #expect(places.countries.map(\.place.name) == ["Germany", "France", "XK"])
        // Two towns with one name stay apart.
        #expect(places.countries[0].towns.map(\.photos) == [["b", "h", "j"], ["d", "i"]])
        #expect(places.countries[0].place.photos == ["b", "d", "h", "i", "j"])
        #expect(places.towns.map(\.id) == ["DE/1", "FR/3", "DE/2", "XK/4"])
        #expect(places["FR"]?.photos == ["a", "e", "f"] && places["FR/3"]?.name == "Paris" && places["IT"] == nil)
    }

    @Test func theCoverIsAFavoriteWithoutUnwantedPeople() {
        let photos = [photo("a", 1, people: ["x"], isFavorite: true), photo("b", 1), photo("c", 1, isFavorite: true), photo("d", 3, people: ["x"])]
        #expect(places(photos)["DE/1"]?.cover == "a")
        #expect(places(photos, unwanted: ["x"])["DE/1"]?.cover == "c")
        #expect(places(photos, unwanted: ["x"])["FR/3"]?.cover == "d")
    }

    @Test func nothingWithoutPlaces() {
        #expect(places([photo("a")]) == PhotoPlaces())
    }

    @Test func takesTheNamesFromTheList() {
        let lake = Photo(id: "a", name: "", width: 1, height: 1, added: .distantPast, place: Place(latitude: 47.4565, longitude: 10.9919))
        #expect(PhotoPlaces([lake]).towns.map(\.name) == ["Grainau"])
    }
}
