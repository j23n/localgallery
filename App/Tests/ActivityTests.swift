import Foundation
import GalleryModel
import GallerySample
import SyncKitUI
import Testing

@testable import LocalGallery

@Suite struct ActivityTests {
    private func activities(
        files: ImportProgress? = nil, photos: OutsideProgress? = nil, faces: LookProgress? = nil,
        tags: LookProgress? = nil, findsFaces: Bool? = true, syncing: SyncLook.Status? = nil
    ) -> Activities {
        Activities(
            files: files, applePhotos: photos, syncing: syncing, tagging: Tagging(look: state(tags)),
            faces: FaceFinding(isOn: findsFaces, isPossible: true, look: state(faces)))
    }

    private func state(_ progress: LookProgress?) -> LookState {
        guard let progress else { return LookState() }
        return LookState(done: progress.done, ready: progress.total - progress.done, isRunning: true)
    }

    @Test func nothingShowsWhileNothingHappens() {
        #expect(activities().list.isEmpty)
    }

    @Test func oneThingShowsItsNumbers() {
        #expect(activities(files: ImportProgress(done: 2, total: 8)).title == "Importing 2 of 8")
        #expect(activities(faces: LookProgress(done: 3, total: 9)).title == "Finding faces, 3 of 9")
        #expect(activities(tags: LookProgress(done: 3, total: 9)).title == "Finding tags, 3 of 9")
    }

    @Test func severalThingsShowHowFarTheSlowestIs() {
        let photos = OutsideProgress(done: 10, total: 100)
        let faces = LookProgress(done: 20, total: 50)
        let tags = LookProgress(done: 30, total: 50)
        let all = activities(photos: photos, faces: faces, tags: tags)
        #expect(all.list.map(\.kind) == [.applePhotos, .faces, .tags])
        #expect(all.fraction == 0.1 && all.title == "Importing, finding faces and tags, 10%")
        #expect(activities(photos: photos, faces: faces).title == "Importing and finding faces, 10%")
        #expect(activities(faces: faces, tags: tags).title == "Finding faces and tags, 40%")
    }

    @Test func whatIsDoneLeavesTheTitle() {
        let done = activities(faces: LookProgress(done: 5, total: 5), tags: LookProgress(done: 1, total: 5))
        #expect(done.title == "Finding tags, 1 of 5" && done.list.count == 2)
        #expect(activities(files: ImportProgress(done: 8, total: 8)).title == "Importing 8 of 8")
    }

    /// Or it would come and go with every photo.
    @Test func whatHasCaughtUpWithAnImportStays() {
        let faces = LookProgress(done: 20, total: 20)
        let photos = OutsideProgress(done: 20, total: 100)
        #expect(activities(photos: photos, faces: faces).title == "Importing and finding faces, 20%")
        let done = OutsideProgress(done: 100, total: 100)
        let tags = LookProgress(done: 90, total: 100)
        #expect(activities(photos: done, tags: tags).title == "Finding tags, 90 of 100")
    }

    @Test func theUploadIsInTheBar() {
        let upload = SyncLook.Status.uploading(Transfer(done: 1_000_000_000, total: 4_000_000_000), files: 300)
        #expect(activities(syncing: .starting).title == "Syncing for the first time")
        #expect(
            activities(syncing: upload).title
                == "Uploading \(Words.bytes(1_000_000_000)) of \(Words.bytes(4_000_000_000))"
        )
        let faces = LookProgress(done: 20, total: 50)
        let tags = LookProgress(done: 30, total: 50)
        let all = activities(faces: faces, tags: tags, syncing: upload)
        #expect(all.list.map(\.kind) == [.sync, .faces, .tags])
        #expect(all.title == "Uploading, finding faces and tags, 25%")
        // Nobody knows how far that is.
        #expect(activities(faces: faces, syncing: .starting).title == "Syncing and finding faces, 40%")
        let photos = OutsideProgress(done: 10, total: 100)
        let three = activities(photos: photos, faces: faces, syncing: upload)
        #expect(three.title == "Importing, uploading, finding faces, 10%")
    }

    @Test func aFewFilesOrAProblemArentInTheBar() {
        let few = SyncLook.Status.uploading(Transfer(done: 1, total: 4), files: 19)
        for status in [few, .busy, .waiting, .done] { #expect(activities(syncing: status).list.isEmpty) }
    }

    @Test func whatThePersonTurnedOffIsLeftOut() {
        #expect(activities(faces: LookProgress(done: 1, total: 2), findsFaces: nil).list.isEmpty)
    }
}

@MainActor @Test func theActivitySaysHowFarSyncIs() async throws {
    let library = SampleLibrary(filled: true, isUploading: true, render: Renderer.jpeg)
    let model = SyncModel(
        app: Libraries.info, service: try await SampleSync(library, isOn: true, uploadsLeft: 300),
        defaults: try freshDefaults())
    await model.start()
    let headline = try #require(model.headline)
    let upload = Transfer(done: 1_000_000_000, total: 4_000_000_000)
    let look = SyncLook(headline, isFirst: model.isFirstSync, upload: upload, files: model.transfers.uploadsLeft)
    #expect(look.status == .uploading(upload, files: 300) && look.fraction == 0.25)
    #expect(look.brief == "\(Words.bytes(1_000_000_000)) of \(Words.bytes(4_000_000_000))")
    #expect(look.filesLeft == "300 files left")
    #expect(SyncLook(headline, isFirst: true, upload: upload, files: 300).status == .starting)
}

@MainActor @Test func theActivitySaysThatSyncHasQuestions() async throws {
    let library = SampleLibrary(filled: true, render: Renderer.jpeg)
    let model = SyncModel(
        app: Libraries.info, service: try await SampleSync(library, isOn: true), defaults: try freshDefaults())
    await model.start()
    func look() throws -> SyncLook {
        SyncLook(
            try #require(model.headline), asksPerson: model.badge > 0, isFirst: model.isFirstSync, upload: nil, files: 0
        )
    }
    let before = try look()
    #expect(before.status == .done)
    model.appQuestions = 2
    let after = try look()
    #expect(after.status == .asking && after.brief == "2 questions for you")
    #expect(after.text.hasSuffix(". The Sync page in the settings says what it needs from you."))
}

@MainActor @Suite struct LookTests {
    private func look(_ state: LookState, isOn: Bool = true) -> Look {
        Look(.tags, LibraryState(tagging: Tagging(isOn: isOn, look: state)))
    }

    @Test func saysHowItIsDoing() {
        #expect(look(LookState(done: 9)).brief == "Up to date")
        #expect(look(LookState(done: 9, ready: 1), isOn: false).brief == "Off")
        // It's about to begin.
        #expect(look(LookState(done: 2, ready: 8)).brief == "2 of 10")
        #expect(look(LookState(done: 2, ready: 8, pause: .lowPower)).brief == "Stopped at 2")
        // It has caught up with an import.
        #expect(look(LookState(done: 2, isRunning: true)).brief == "2 of 2")
        #expect(look(LookState(done: 2, failed: 1)).status == .failed)
        #expect(look(LookState(done: 2, away: 3)).brief == "Waiting for 3 photos")
    }

    @Test func offersToResumeWhereThatHelps() {
        #expect(look(LookState(ready: 8, pause: .lowPower)).canResume)
        #expect(look(LookState(ready: 8, pause: .hot)).canResume)
        #expect(look(LookState(done: 2, failed: 1)).canResume)
        #expect(!look(LookState(ready: 8, pause: .tooHot)).canResume)
        #expect(!look(LookState(done: 2, away: 3)).canResume && !look(LookState(done: 2, ready: 3)).canResume)
        #expect(!look(LookState(ready: 8, pause: .lowPower), isOn: false).canResume)
    }

    @Test func onlyDevicesThatCanFindFacesShowThem() {
        #expect(Look.all(LibraryState()).map(\.kind) == [.tags])
        #expect(Look.all(LibraryState(faceFinding: FaceFinding(isPossible: true))).map(\.kind) == [.faces, .tags])
    }
}

/// A click on the bar opens the activity window, and only the person's own choice
/// of the import calls `open()`.
@MainActor @Test func anImportLooksOnlyWhenItIsAskedTo() async throws {
    let photos = CountingPhotos()
    let photosImport = PhotosImport(
        from: photos, into: SampleLibrary(filled: false, render: Renderer.jpeg), defaults: try freshDefaults())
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

/// The app was closed in the middle of a copy.
@MainActor @Test func aCopyGoesOnAfterARestart() async throws {
    let library = SampleLibrary(filled: false, render: Renderer.jpeg)
    let defaults = try freshDefaults()
    func open() -> PhotosImport { PhotosImport(from: SampleOutsideLibrary(), into: library, defaults: defaults) }
    func wait(_ model: PhotosImport) async throws {
        for _ in 0..<600 where model.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.isRunning && model.failure == nil)
    }
    let first = open()
    first.look()
    try await wait(first)
    let album = try #require(first.contents?.albums.first { $0.kind == .album && $0.photos.count > 1 })
    first.copy(album: album.id)
    for _ in 0..<600 where (first.progress?.done ?? 0) < 1 { try await Task.sleep(for: .milliseconds(5)) }
    first.pause()
    try await wait(first)
    let left = try #require(first.left)
    #expect(left.album == album.id && left.done >= 1 && left.total == album.photos.count)

    let second = open()
    #expect(second.step == .copy && second.left == left && second.contents == nil)
    // Nothing starts by itself.
    second.open()
    #expect(!second.isRunning)
    second.resume()
    for _ in 0..<600 where !second.isCopied { try await Task.sleep(for: .milliseconds(50)) }
    #expect(second.isCopied && second.left == nil && second.known.count == album.photos.count)

    let third = open()
    #expect(third.step == .look && third.left == nil)
}

/// Settings that no other test sees.
private func freshDefaults() throws -> UserDefaults { try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)")) }

/// Has nothing, and counts how often it's asked.
private actor CountingPhotos: OutsideLibrary {
    private(set) var looks = 0

    func contents(report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> OutsideContents {
        looks += 1
        return OutsideContents(photos: [], albums: [], otherAlbums: 0)
    }

    func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {}
}
