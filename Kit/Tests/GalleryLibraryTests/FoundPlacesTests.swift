import Foundation
@testable import GalleryLibrary
import GalleryModel
import Testing

/// What the app finds about places never wins over what the person says.
@Suite struct FoundPlacesTests {
    private let rome = Place(latitude: 41.9, longitude: 12.5), siena = Place(latitude: 43.3, longitude: 11.3)
    private let world: World
    init() throws { world = try World() }

    @Test func thePersonWins() async throws {
        let library = try await world.first()
        let photos = try await library.add(world.file("a.jpg", "photo a")).added + library.add(world.file("b.jpg", "photo b")).added
        func places() async -> [String] {
            let all = await library.state().photos
            return photos.map { id in all.first { $0.id == id }.map { "\($0.place?.text ?? "-") \($0.placeOrigin)" } ?? "" }
        }
        #expect(await places() == ["- file", "- file"])
        try await library.perform(.addFoundPlaces([photos[0]: rome, "photo:gone": rome]))
        #expect(await places() == ["41.9,12.5 nearby", "- file"])
        try await library.perform(.setPlace(photos, siena))
        try await library.perform(.addFoundPlaces([photos[0]: rome, photos[1]: rome]))
        #expect(await places() == ["43.3,11.3 person", "43.3,11.3 person"])
        try await library.perform(.setPlace(photos, nil))
        try await library.perform(.addFoundPlaces([photos[0]: rome, photos[1]: rome]))
        #expect(await places() == ["- removed", "- removed"])
        await library.close()
    }

    @Test func twoDevicesThatFindAndSetAPlaceAgree() async throws {
        let mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let photo = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await world.settle(mac, phone)
        try await mac.perform(.addFoundPlaces([photo: rome]))
        try await phone.perform(.setPlace([photo], siena))
        try await world.settle(mac, phone)
        for library in [mac, phone] {
            let state = await library.state()
            #expect(state.photos[0].place == siena && state.photos[0].placeOrigin == .person && state.reviews.isEmpty)
        }
        await mac.close()
        await phone.close()
    }

    /// A photo that the person deleted stays deleted when another device finds its place.
    @Test func aFoundPlaceIsNoChangeByThePerson() async throws {
        let mac = try await world.first(), phone = try await world.join("Phone", to: mac)
        let photo = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await world.settle(mac, phone)
        try await mac.perform(.trash([photo]))
        try await phone.perform(.addFoundPlaces([photo: rome]))
        try await world.settle(mac, phone)
        #expect(await phone.state().photos[0].trashed != nil)
        #expect(await phone.state().reviews.isEmpty)
        await mac.close()
        await phone.close()
    }
}
