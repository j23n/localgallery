import Foundation
import GalleryModel
import SyncKit

/// The library as the person left it, while the rest of it opens behind that.
///
/// What it shows may be a little old for that moment. It shows pictures at
/// once, too. Everything else waits until the library is open, and from then on
/// it only passes everything on.
public final class OpeningLibrary: Library {
    private let left: LibraryState
    private let engine: SyncEngine
    public let shelf: (any PictureShelf)?
    private let opener: SyncedLibraryOpener

    init(_ left: LibraryState, engine: SyncEngine, shelf: any PictureShelf, opener: SyncedLibraryOpener) {
        (self.left, self.engine, self.shelf, self.opener) = (left, engine, shelf, opener)
    }

    private func library() async throws -> SyncedLibrary { try await opener.open() }

    /// What it was left with first, if the library isn't open yet. That alone
    /// doesn't open it, so the first screen has the device to itself.
    public func updates() -> AsyncStream<LibraryState> {
        let states = States(self)
        return AsyncStream { await states.next() }
    }

    private actor States {
        private let library: OpeningLibrary
        private var hasBegun = false
        private var states: AsyncStream<LibraryState>.AsyncIterator?

        init(_ library: OpeningLibrary) { self.library = library }

        func next() async -> LibraryState? {
            if !hasBegun {
                hasBegun = true
                if await !library.opener.isOpen { return library.left }
            }
            if states == nil { states = try? await library.library().updates().makeAsyncIterator() }
            var iterator = states
            let state = await iterator?.next(isolation: self)
            states = iterator
            return state
        }
    }

    public func picture(of photo: String, edit: EditID?, size: PictureSize) async throws -> Data {
        if await !opener.isOpen, let picture = await pictureHere(of: photo, edit: edit, size: size) { return picture }
        return try await library().picture(of: photo, edit: edit, size: size)
    }

    /// Nil when it isn't on this device. The photo's document knows its file.
    private func pictureHere(of photo: String, edit: EditID?, size: PictureSize) async -> Data? {
        guard let id = DocumentID(photo), let reference = try? await engine.read(id, { PhotoEntry(id, $0)?.reference(size, edit) }).flatMap(\.self),
              engine.isOnDevice(reference) else { return nil }
        return try? await engine.read(reference)
    }

    // MARK: What waits

    /// The stream that the library gives, once it's open.
    private func passOn<Element: Sendable>(_ stream: @escaping @Sendable (SyncedLibrary) -> AsyncThrowingStream<Element, any Error>) -> AsyncThrowingStream<Element, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await element in try await stream(library()) { continuation.yield(element) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func perform(_ change: LibraryChange) async throws { try await opener.perform(change) }
    public func original(of photo: String) async throws -> URL { try await library().original(of: photo) }
    public func liveVideo(of photo: String) async throws -> URL { try await library().liveVideo(of: photo) }
    public func release(_ url: URL) async { try? await library().release(url) }
    public func importFiles(_ urls: [URL]) -> AsyncThrowingStream<ImportProgress, any Error> { passOn { $0.importFiles(urls) } }

    public func imported(from contents: OutsideContents) async -> Set<OutsidePhoto.ID> { (try? await library().imported(from: contents)) ?? [] }
    public func importPhotos(_ contents: OutsideContents, from outside: any OutsideLibrary, album: OutsideAlbum.ID?) -> AsyncThrowingStream<OutsideProgress, any Error> {
        passOn { $0.importPhotos(contents, from: outside, album: album) }
    }
    public func check(_ contents: OutsideContents) -> AsyncThrowingStream<OutsideCheck, any Error> { passOn { $0.check(contents) } }
    public func backedUp(from contents: OutsideContents, comparing outside: (any OutsideLibrary)?) async throws -> Set<OutsidePhoto.ID> {
        try await library().backedUp(from: contents, comparing: outside)
    }
    public func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<ExportProgress, any Error> { passOn { $0.exportFiles(selection, to: folder) } }

    public func transfer() async throws { try await library().transfer() }
    public func setUploadsOnCellular(_ uploads: Bool) async throws { try await library().setUploadsOnCellular(uploads) }
    public func setKeepsOriginals(_ keeps: Bool) async throws { try await library().setKeepsOriginals(keeps) }
    public func freeUpSpace() async throws -> Int64 { try await library().freeUpSpace() }
    public func resumeLooking() async { await (try? library())?.resumeLooking() }
}
