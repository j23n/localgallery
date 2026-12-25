import Foundation
import GalleryModel
import GalleryPlaces
import GallerySample
import Testing

@testable import LocalGallery

@MainActor @Test func placesFollowTheLibrary() async throws {
    let library = LibraryModel(
        SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
    let following = Task { await library.follow() }
    defer { following.cancel() }
    func wait(until isTrue: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(20)
        while !isTrue(), Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isTrue())
    }

    try await wait { library.places.isLoaded }
    let places = library.places.found
    #expect(places.countries.first?.id == "DE")
    let town = try #require(places.towns.first { $0.photos.contains("photo:lake") })
    #expect(town.name == "Grainau")
    #expect(library.photos(in: .place(town.id)).map(\.id) == town.photos)
    #expect(library.places.count == library.index.grid.filter { $0.place != nil }.count)

    let world = try #require(library.places.area).padded()
    let spots = await library.places.map.spots(level: 0, in: world)
    #expect(spots.count == 1)
    #expect(library.photos(in: .spot(spots[0])).count == library.places.count)

    // A change that moves no photo leaves the map alone.
    let version = library.places.version
    #expect(await library.perform(.setFavorite(["photo:lake"], true)))
    try await wait { library.places.found[town.id]?.cover == "photo:lake" }
    #expect(library.places.version == version)

    #expect(await library.perform(.trash(["photo:lake"])))
    try await wait { library.places.version > version }
    #expect(library.places.found[town.id]?.photos.contains("photo:lake") == false)
    #expect(library.photos(in: .spot(spots[0])).count == library.places.count)
}
