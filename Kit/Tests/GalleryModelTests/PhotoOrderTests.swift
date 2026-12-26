import Foundation
import GalleryModel
import Testing

private func photo(_ id: String, name: String = "", taken: Double? = nil, added: Double = 0, bytes: Int64 = 0) -> Photo {
    Photo(
        id: id, name: name, width: 1, height: 1, originalBytes: bytes, added: Date(timeIntervalSince1970: added),
        taken: taken.map { CaptureDate(date: Date(timeIntervalSince1970: $0), offset: 0) })
}

@Test func photosSortByEachKeyInBothDirections() {
    let photos = [
        photo("a", name: "c.jpg", taken: 30, added: 100, bytes: 5),
        photo("b", name: "a.jpg", taken: 20, added: 300, bytes: 9),
        photo("c", name: "b.jpg", taken: 10, added: 200, bytes: 7),
    ]
    func ids(_ key: PhotoOrder.Key, _ isAscending: Bool? = nil) -> [String] {
        photos.sorted(by: PhotoOrder(key, isAscending: isAscending)).map(\.id)
    }
    #expect(ids(.taken) == ["a", "b", "c"] && ids(.taken, true) == ["c", "b", "a"])
    #expect(ids(.added) == ["b", "c", "a"] && ids(.added, true) == ["a", "c", "b"])
    #expect(ids(.size) == ["b", "c", "a"] && ids(.size, true) == ["a", "c", "b"])
    #expect(ids(.name) == ["b", "c", "a"] && ids(.name, false) == ["a", "c", "b"])
}

@Test func anAlbumKeepsItsOwnOrder() {
    let photos = [photo("b", taken: 1), photo("a", taken: 3), photo("c", taken: 2)]
    #expect(photos.sorted(by: PhotoOrder(.album)) == photos)
}

@Test func theStartingOrderIsTheLibrarys() {
    // Without a date, a photo counts from when it was added. The same time goes by the ID.
    let photos = [photo("d", added: 40), photo("c", taken: 30), photo("b", taken: 30), photo("a", taken: 10)]
    #expect(photos.shuffled().sorted(by: .newestFirst) == photos)
    // The other way round is exactly that backward, also for the same time.
    #expect(photos.sorted(by: PhotoOrder(.taken, isAscending: true)) == photos.reversed())
}

@Test func photosOfTheSameSizeGoByTheirDate() {
    let photos = [photo("a", taken: 10, bytes: 1), photo("b", taken: 30, bytes: 1), photo("c", taken: 20, bytes: 2)]
    #expect(photos.sorted(by: PhotoOrder(.size)).map(\.id) == ["c", "b", "a"])
}

@Test func namesSortAsAPersonReadsThem() {
    let names = ["2.jpg", "10.jpg", "Éibsee.jpg", "IMG_9.HEIC", "img_10.heic", "IMG_0011.HEIC", "IMG_100.HEIC", "lake.jpg"]
    let photos = names.map { photo($0, name: $0) }
    #expect(photos.reversed().sorted(by: PhotoOrder(.name)).map(\.name) == names)
}

@Test func anOrderIsKeptAsText() {
    for key in PhotoOrder.Key.allCases {
        for isAscending in [true, false] {
            let order = PhotoOrder(key, isAscending: isAscending)
            #expect(PhotoOrder(text: order.text) == order)
        }
    }
    #expect(PhotoOrder(.size).text == "size" && PhotoOrder(text: "size.ascending") == PhotoOrder(.size, isAscending: true))
    #expect(PhotoOrder(text: "") == nil && PhotoOrder(text: "color") == nil && PhotoOrder(text: "size.up") == nil)
}

@Test func similarGroupsSortByNumberOrDate() {
    // The newest first, as in the library's state.
    let groups = [("a", 2), ("b", 4), ("c", 2), ("d", 3)].map { name, count in
        SimilarGroup(photos: (0..<count).map { "\(name)\($0)" })
    }
    func names(_ order: SimilarOrder) -> [String] { groups.sorted(by: order).map { String($0.id.prefix(1)) } }
    #expect(names(.newest) == ["a", "b", "c", "d"])
    #expect(names(.oldest) == ["d", "c", "b", "a"])
    #expect(names(.most) == ["b", "d", "a", "c"])
    #expect(names(.fewest) == ["a", "c", "d", "b"])
}
