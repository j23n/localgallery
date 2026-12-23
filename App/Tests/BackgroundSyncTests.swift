import GalleryModel
import Testing

@testable import LocalGallery

@Test func theUploadComesAfterTheImport() {
    let half = SyncStep(importing: ImportProgress(done: 5, total: 10), upload: Transfer(done: 1, total: 4))
    #expect(half.fraction == 0.25 && half.title == "Adding your photos")
    #expect(SyncStep(importing: nil, upload: Transfer(done: 1, total: 4)).fraction == 0.625)
    #expect(SyncStep(importing: ImportProgress(done: 0, total: 0), upload: nil).fraction == 0)
    // Between two uploads nothing is known, so what was shown stays.
    #expect(SyncStep(importing: nil, upload: nil).fraction == 0)
}
