import Foundation
import GalleryModel
import Testing

@testable import LocalGallery

private func photos(_ count: Int) -> [Photo] {
    (0..<count).map { Photo(id: "\($0)", name: "\($0).jpg", width: 4, height: 3, added: Date(timeIntervalSince1970: 0)) }
}

@Test func thePagerHoldsOnlyPagesNearTheOpenPhoto() {
    let photos = photos(50_000)
    #expect(PageRow.pages(of: photos, around: 25_000).map(\.place) == [24_999, 25_000, 25_001])
    #expect(PageRow.pages(of: photos, around: 25_000).map(\.id) == ["24999", "25000", "25001"])
    #expect(PageRow.pages(of: photos, around: 0).map(\.place) == [0, 1])
    #expect(PageRow.pages(of: photos, around: 49_999).map(\.place) == [49_998, 49_999])
    #expect(PageRow.pages(of: photos, around: nil).isEmpty)
    #expect(PageRow.pages(of: [], around: 0).isEmpty)
}

@Test func aPhotoThatIsGoneLeavesItsPlaceToTheNextOne() {
    let photos = photos(10)
    #expect(PageRow.place(of: "4", in: photos, last: 7) == 4)
    #expect(PageRow.place(of: "gone", in: photos, last: 7) == 7)
    // It was the last one.
    #expect(PageRow.place(of: "gone", in: photos, last: 10) == 9)
    #expect(PageRow.place(of: "gone", in: [], last: 0) == nil)
    // It isn't there yet.
    #expect(PageRow.place(of: "gone", in: photos, last: nil) == nil)
}

@Test func thePagerKnowsWhenItIsBetweenTwoPages() {
    // An iPad's pager gets narrower when the details open.
    #expect(PageStop(x: 3 * 834, width: 834) == PageStop(page: 3, width: 834))
    #expect(PageStop(x: 3 * 834, width: 514) != PageStop(page: 5, width: 514))
    #expect(!PageStop(x: 3 * 834, width: 514).isExact)
    // Exact far out in the row, too.
    #expect(PageStop(x: 49_999 * 834, width: 834) == PageStop(page: 49_999, width: 834))
    #expect(!PageStop(x: 49_999 * 834 + 2, width: 834).isExact)
}

@Test func aSwipeStopsAtTheNextPageOrTheSame() {
    #expect(OnePageAtATime.stop(for: 1800, from: 1206, width: 402) == 1608)
    #expect(OnePageAtATime.stop(for: 9000, from: 1206, width: 402) == 1608)
    #expect(OnePageAtATime.stop(for: -500, from: 1206, width: 402) == 804)
    #expect(OnePageAtATime.stop(for: 1300, from: 1206, width: 402) == 1206)
    // The row isn't laid out yet.
    #expect(OnePageAtATime.stop(for: 7, from: 0, width: 0) == 7)
}
