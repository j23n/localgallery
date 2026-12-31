import Foundation
import GalleryLibrary
import GalleryModel
import GallerySample
import SyncKitUI

/// Where the library comes from: this device, or the samples.
enum LibrarySource: Sendable {
    case synced(SyncedLibraryOpener)
    case sample(Sample)

    enum Sample { case filled, faces, similar, manySimilar, missing, looking, paused, uploading, large, busy, notices, new }

    /// A library, and what the shared sync screens need from it.
    struct Opened: Sendable {
        let library: any Library
        let sync: any SyncService
        /// Whether the first launch comes first.
        var isNew = false
        /// Runs when the person is done with the first launch.
        var begin: @Sendable () async -> Void = {}
        /// Runs when the person leaves the app, which may stop then.
        var leave: @Sendable () async -> Void = {}
        /// Says that something changed here, so that it's time to sync.
        var edits = AsyncStream<Void> { $0.finish() }
    }

    /// The library as the person left it, to show until it's open. Nil when
    /// there's none, or it opens as fast without.
    func openAsLeft() async -> (any Library)? {
        guard case .synced(let opener) = self else { return nil }
        return await opener.openAsLeft()
    }

    func open() async throws -> Opened {
        switch self {
        case .synced(let opener):
            let library = try await opener.open()
            return await Opened(
                library: library, sync: LibrarySync(library), isNew: library.isNew(), begin: { await library.begin() },
                leave: { await library.leave() }, edits: library.edits)
        case .sample(let sample):
            let isNew = sample == .new
            let similar =
                switch sample {
                case .similar: 4
                case .manySimilar: 500
                default: 0
                }
            let isLarge = sample == .large || sample == .busy
            let library =
                isLarge
                ? SampleLibrary.large(render: Renderer.jpeg)
                : SampleLibrary(
                    filled: !isNew, findsFaces: sample == .faces, similar: similar,
                    missesPlaces: sample == .missing,
                    isLooking: sample == .looking || sample == .paused, pause: sample == .paused ? .lowPower : nil,
                    isUploading: sample == .uploading, render: Renderer.jpeg)
            if sample == .busy { Task { await library.keepChanging() } }
            let sync = try await SampleSync(
                library, isOn: !isNew, hasNews: sample == .notices, uploadsLeft: sample == .uploading ? 13_284 : 0)
            return Opened(library: library, sync: sync, isNew: isNew)
        }
    }

    /// Returns once the changes are made that wait for the library to open.
    func finishChanges() async { if case .synced(let opener) = self { await opener.finishChanges() } }

    /// Moves a library aside that can't be opened, so that the next one starts
    /// empty.
    func moveAside() async throws { if case .synced(let opener) = self { try await opener.moveAside() } }
}
