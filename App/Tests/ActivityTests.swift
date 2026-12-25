import Foundation
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

@Suite struct ActivityTests {
    private func activities(
        files: ImportProgress? = nil, photos: OutsideProgress? = nil, faces: LookProgress? = nil,
        tags: LookProgress? = nil, findsFaces: Bool? = true
    ) -> Activities {
        Activities(
            files: files, applePhotos: photos, tagging: Tagging(progress: tags),
            faces: FaceFinding(isOn: findsFaces, isPossible: true, progress: faces))
    }

    @Test func nothingShowsWhileNothingHappens() {
        #expect(activities().list.isEmpty && activities().alongside.isEmpty)
    }

    @Test func oneThingShowsItsNumbers() {
        #expect(activities(files: ImportProgress(done: 2, total: 8)).title == "Importing 2 of 8")
        #expect(activities(faces: LookProgress(done: 3, total: 9)).title == "Finding faces, 3 of 9")
        #expect(activities(tags: LookProgress(done: 3, total: 9)).title == "Finding tags, 3 of 9")
    }

    @Test func severalThingsShowHowFarTheyAreTogether() {
        let photos = OutsideProgress(done: 10, total: 100)
        let faces = LookProgress(done: 20, total: 50)
        let tags = LookProgress(done: 30, total: 50)
        let all = activities(photos: photos, faces: faces, tags: tags)
        #expect(all.list.map(\.kind) == [.applePhotos, .faces, .tags])
        #expect(all.fraction == 0.3 && all.title == "Importing, finding faces and tags, 30%")
        #expect(activities(photos: photos, faces: faces).title == "Importing and finding faces, 20%")
        #expect(activities(faces: faces, tags: tags).title == "Finding faces and tags, 50%")
    }

    @Test func whatIsDoneLeavesTheTitle() {
        let done = activities(faces: LookProgress(done: 5, total: 5), tags: LookProgress(done: 1, total: 5))
        #expect(done.title == "Finding tags, 1 of 5" && done.list.count == 2)
        #expect(activities(files: ImportProgress(done: 8, total: 8)).title == "Importing 8 of 8")
    }

    /// An import looks at each photo itself, so there's nothing to count.
    @Test func anImportFindsFacesAndTagsAlongside() {
        let photos = OutsideProgress(done: 1, total: 4)
        #expect(activities(photos: photos).alongside == [.faces, .tags])
        #expect(activities(photos: photos, findsFaces: nil).alongside == [.tags])
        #expect(activities(photos: photos, faces: LookProgress(done: 1, total: 2)).alongside == [.tags])
    }
}

/// A click on the bar opens the import window, and only the person's own choice
/// of the import calls `open()`.
@MainActor @Test func anImportLooksOnlyWhenItIsAskedTo() async throws {
    let photos = CountingPhotos()
    let photosImport = PhotosImport(from: photos, into: SampleLibrary(filled: false, render: Renderer.jpeg))
    #expect(!photosImport.isRunning && photosImport.contents == nil)
    #expect(await photos.looks == 0)

    photosImport.open()
    #expect(photosImport.isRunning)
    while photosImport.isRunning { try await Task.sleep(for: .milliseconds(5)) }
    #expect(photosImport.contents != nil)

    // It keeps what it found when the window opens again.
    photosImport.open()
    #expect(!photosImport.isRunning)
    #expect(await photos.looks == 1)
}

/// Has nothing, and counts how often it's asked.
private actor CountingPhotos: OutsideLibrary {
    private(set) var looks = 0

    func contents(report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> OutsideContents {
        looks += 1
        return OutsideContents(photos: [], albums: [], otherAlbums: 0)
    }

    func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {}
}
