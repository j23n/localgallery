import Automerge
import Foundation
@testable import GalleryLibrary
import GalleryModel
import Testing

/// Only what a photo's file says or the person confirmed is its place.
@Suite struct StoredPlaceTests {
    private let rome = Place(latitude: 41.9, longitude: 12.5), siena = Place(latitude: 43.3, longitude: 11.3)
    private let world: World
    init() throws { world = try World() }

    @Test func placesComeAndGo() async throws {
        let library = try await world.first()
        let photos = try await library.add(world.file("a.jpg", "photo a")).added + library.add(world.file("b.jpg", "photo b")).added
        func places() async -> [String] {
            let all = await library.state().photos
            return photos.map { id in all.first { $0.id == id }.map { "\($0.place?.text ?? "-") \($0.placeOrigin)" } ?? "" }
        }
        #expect(await places() == ["- file", "- file"])
        try await library.perform(.setPlaces([photos[0]: rome, photos[1]: siena]))
        #expect(await places() == ["41.9,12.5 person", "43.3,11.3 person"])
        try await library.perform(.forgetPlaces([photos[0]]))
        #expect(await places() == ["- file", "43.3,11.3 person"])
        try await library.perform(.setPlace(photos, nil))
        #expect(await places() == ["- removed", "- removed"])
        await library.close()
    }

    /// The app once wrote places without asking. They wait for the person now.
    @Test func aPlaceThatTheAppFilledInDoesNotCount() throws {
        let document = Document()
        try document.put("foundPlace", rome.text)
        #expect(StoredPlace(Fields(document)).place == nil && StoredPlace(Fields(document)).origin == .file)
        try StoredPlace.set(siena, in: document)
        #expect(StoredPlace(Fields(document)).place == siena)
    }
}
