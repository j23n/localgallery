import Foundation
import GalleryModel
import Testing

@testable import LocalGallery

private func photos(_ count: Int) -> [Photo] {
    (0..<count).map { Photo(id: "\($0)", name: "\($0).jpg", width: 4, height: 3, added: Date(timeIntervalSince1970: 0)) }
}

@Test func thePagerHoldsAllOfAFewPhotos() {
    let photos = photos(2000)
    #expect(NearbyPhotos(around: "1999").part(of: photos).count == 2000)
}

@Test func thePagerHoldsOnlyPhotosNearTheOpenOne() {
    let photos = photos(50_000)
    #expect(NearbyPhotos(around: "49000").part(of: photos).indices == 48_000..<50_000)
    #expect(NearbyPhotos(around: "3").part(of: photos).indices == 0..<1004)
}

@Test func thePagerMovesOnNearItsEnd() {
    let photos = photos(50_000)
    var nearby = NearbyPhotos(around: "25000")
    // Most steps leave the part as it is, so nothing moves on the screen.
    nearby.follow("25900", in: photos)
    #expect(nearby.part(of: photos).indices == 24_000..<26_001)
    nearby.follow("25901", in: photos)
    #expect(nearby.part(of: photos).indices == 24_901..<26_902)
    nearby.follow("25000", in: photos)
    #expect(nearby.part(of: photos).indices == 24_000..<26_001)
}

@Test func thePagerStaysInPlaceWhenThePhotoInItsMiddleIsDeleted() {
    var photos = photos(50_000), nearby = NearbyPhotos(around: "25000")
    nearby.follow("25000", in: photos)
    photos.remove(at: 25_000)
    #expect(nearby.part(of: photos).contains { $0.id == "25001" })
    nearby.follow("25001", in: photos)
    #expect(nearby.part(of: photos).indices == 24_000..<26_001)
}
