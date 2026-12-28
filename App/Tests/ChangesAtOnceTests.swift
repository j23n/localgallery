import Foundation
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

/// The sample library, which makes no change before it's told to, like one that
/// is still opening.
private actor HeldLibrary: Library {
    private let library = SampleLibrary(filled: true, render: Renderer.jpeg)
    private var waiting: [CheckedContinuation<Void, any Error>] = []
    private var isHeld = true

    var count: Int { waiting.count }

    /// - Parameter failure: what the changes that wait fail with.
    func release(failure: LibraryError? = nil) {
        isHeld = failure != nil
        for change in waiting { if let failure { change.resume(throwing: failure) } else { change.resume() } }
        waiting = []
    }

    func perform(_ change: LibraryChange) async throws {
        if isHeld { try await withCheckedThrowingContinuation { waiting.append($0) } }
        try await library.perform(change)
    }

    nonisolated func updates() -> AsyncStream<LibraryState> { library.updates() }
    func picture(of photo: EntityID, edit: EditID?, size: PictureSize) async throws -> Data {
        try await library.picture(of: photo, edit: edit, size: size)
    }
    func original(of photo: EntityID) async throws -> URL { try await library.original(of: photo) }
    func liveVideo(of photo: EntityID) async throws -> URL { try await library.liveVideo(of: photo) }
    func release(_ url: URL) async { await library.release(url) }
    nonisolated func importFiles(_ urls: [URL]) -> AsyncThrowingStream<ImportProgress, any Error> {
        library.importFiles(urls)
    }
    func imported(from contents: OutsideContents) async -> Set<OutsidePhoto.ID> {
        await library.imported(from: contents)
    }
    nonisolated func importPhotos(
        _ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?
    ) -> AsyncThrowingStream<OutsideProgress, any Error> { library.importPhotos(contents, from: outside, album: album) }
    nonisolated func check(_ contents: OutsideContents) -> AsyncThrowingStream<OutsideCheck, any Error> {
        library.check(contents)
    }
    func backedUp(from contents: OutsideContents, comparing outside: (any OutsideLibrary)?) async throws -> Set<
        OutsidePhoto.ID
    > {
        await library.backedUp(from: contents, comparing: outside)
    }
    nonisolated func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<
        ExportProgress, any Error
    > {
        library.exportFiles(selection, to: folder)
    }
    func transfer() async throws { try await library.transfer() }
    func setUploadsOnCellular(_ uploads: Bool) async throws { try await library.setUploadsOnCellular(uploads) }
    func setKeepsOriginals(_ keeps: Bool) async throws { try await library.setKeepsOriginals(keeps) }
    func freeUpSpace() async throws -> Int64 { try await library.freeUpSpace() }
    func resumeLooking() async { await library.resumeLooking() }
}

@MainActor struct ChangesAtOnceTests {
    private func wait(until isTrue: () async -> Bool) async throws {
        let end = Date.now.addingTimeInterval(20)
        while await !isTrue(), Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await isTrue())
    }

    @Test func aChangeShowsBeforeTheLibraryHasMadeIt() async throws {
        let held = HeldLibrary()
        let library = LibraryModel(held, addressBook: SampleAddressBook())
        let following = Task { await library.follow() }
        defer { following.cancel() }
        try await wait { library.isLoaded }
        let photo = try #require(library.index.grid.first { !$0.isFavorite }).id
        let count = library.index.grid.count

        library.send(.setFavorite([photo], true))
        try await wait { library.index.photos[photo]?.isFavorite == true }
        #expect(library.photos(in: .favorites).contains { $0.id == photo })
        library.send(.trash([photo]))
        try await wait { library.index.grid.count == count - 1 }
        #expect(library.photos(in: .trashed).contains { $0.id == photo && $0.isFavorite })

        try await wait { await held.count == 2 }
        await held.release()
        try await wait {
            let made = await held.updates().first { @Sendable _ in true }?.photos.first { $0.id == photo }
            return made?.isFavorite == true && made?.trashed != nil
        }
        #expect(library.index.grid.count == count - 1 && library.failure == nil)
    }

    @Test func aChangeThatFailsGoesAgain() async throws {
        let held = HeldLibrary()
        let library = LibraryModel(held, addressBook: SampleAddressBook())
        let following = Task { await library.follow() }
        defer { following.cancel() }
        try await wait { library.isLoaded }
        let before = library.state
        let photo = try #require(library.index.grid.first).id

        library.send(.trash([photo]))
        try await wait { await held.count == 1 && library.index.photos[photo]?.trashed != nil }
        await held.release(failure: .notFound)
        try await wait { library.failure != nil && library.index.photos[photo]?.trashed == nil }
        #expect(library.state == before)
    }
}
