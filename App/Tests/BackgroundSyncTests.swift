import GalleryModel
import Testing

@testable import LocalGallery

@Test func theUploadComesAfterTheImport() {
    let upload = SyncStatus(upload: Transfer(done: 1, total: 4))
    let half = SyncStep(importing: ImportProgress(done: 5, total: 10), sync: upload)
    #expect(half.fraction == 0.25 && half.title == "Adding your photos")
    #expect(SyncStep(importing: nil, sync: upload).fraction == 0.625)
    #expect(SyncStep(importing: ImportProgress(done: 0, total: 0), sync: SyncStatus()).fraction == 0)
    // Between two uploads nothing is known, so what was shown stays.
    #expect(SyncStep(importing: nil, sync: SyncStatus()).fraction == 0)
}

@Test func theUploadWaitsForAnotherConnection() {
    var sync = SyncStatus(upload: Transfer(done: 1, total: 4))
    sync.uploadPause = .cellular
    let step = SyncStep(importing: nil, sync: sync)
    #expect(step.title == "Your photos are added" && step.fraction == 0.625)
    #expect(step.detail == "They upload once you’re off cellular data")
    sync.uploadPause = .lowData
    #expect(SyncStep(importing: nil, sync: sync).detail == "They upload once Low Data Mode is off")
    // The import goes on meanwhile.
    #expect(SyncStep(importing: ImportProgress(done: 5, total: 10), sync: sync).title == "Adding your photos")
}
