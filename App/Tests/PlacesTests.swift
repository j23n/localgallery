import CoreGraphics
import Foundation
import GalleryModel
import GalleryPlaces
import GallerySample
import MapKit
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

/// What a click on a pin does, as MapKit tells it.
@MainActor @Test func aPinOpensItsPhotos() async throws {
    let photos = [("a", 47.4565), ("b", 47.4566), ("c", 52.52)].map { id, latitude in
        Photo(
            id: id, name: "", width: 1, height: 1, added: .distantPast,
            place: Place(latitude: latitude, longitude: 10.9919))
    }
    var opened: [PhotoSpot] = []
    let places = photos.compactMap(\.place)
    let library = SampleLibrary(filled: true, render: Renderer.jpeg)
    let keeper = PinMap(
        area: try #require(MapArea(around: places)), places: { places }, map: PhotoMap(photos), version: 0,
        photos: Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) }), pictures: PictureCache(library),
        scale: 2, open: { opened.append($0) }
    ).makeCoordinator()
    let view = MKMapView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    view.delegate = keeper
    keeper.begin(view)
    let end = Date.now.addingTimeInterval(20)
    while view.annotations.count < 2, Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
    #expect(view.annotations.count == 2)

    for annotation in view.annotations {
        keeper.mapView(view, didSelect: MKAnnotationView(annotation: annotation, reuseIdentifier: nil))
    }
    #expect(Set(opened.map(\.photos)) == [["a", "b"], ["c"]])
    #expect(view.selectedAnnotations.isEmpty)
}

@Test func aPinShowsItsPhotoAndHowManyThereAre() throws {
    let side = Int(PinPicture.side) * 2
    let one = try #require(PinPicture.draw(nil, count: 1, scale: 2)).image
    let many = try #require(PinPicture.draw(nil, count: 1234, scale: 2)).image
    #expect(one.width == side && one.height == side)
    // The number is at the upper right corner, and nothing is at the edge.
    let corner = (x: 146, y: 14)
    #expect(try color(of: one, at: corner.x, corner.y).alpha < 128)
    #expect(try color(of: many, at: corner.x, corner.y).alpha == 255)
    #expect(try color(of: many, at: 0, 0).alpha == 0)
    #expect(try color(of: one, at: 80, 80).alpha == 255)
}

@Test func theSmallMapHasNorthAtTheTop() throws {
    // Between Denmark and Sicily, with the Baltic Sea at the top and Tunisia at the bottom.
    let area = MapArea(center: Place(latitude: 47, longitude: 11), height: 20, width: 10)
    let frame = MapFrame(area, width: 400, height: 340, margins: .init(top: 40, bottom: 40, sides: 40))
    let image = try #require(WorldPicture.draw(frame, scale: 1)).image
    #expect(image.width == 400 && image.height == 340)
    func isLand(_ latitude: Double, _ longitude: Double) throws -> Bool {
        let point = frame.point(Place(latitude: latitude, longitude: longitude))
        let color = try color(of: image, at: Int(point.x), Int(point.y))
        return color.red > color.blue
    }
    #expect(try isLand(51, 10))
    #expect(try isLand(44.5, 11))
    #expect(try !isLand(56, 4))
    #expect(try !isLand(40, 12))
}

private func color(of image: CGImage, at x: Int, _ y: Int) throws -> (red: UInt8, blue: UInt8, alpha: UInt8) {
    let data = try #require(image.dataProvider?.data as Data?)
    let place = y * image.bytesPerRow + x * 4
    return (data[place], data[place + 2], data[place + 3])
}
