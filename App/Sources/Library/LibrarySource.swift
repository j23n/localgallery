import Foundation
import GalleryLibrary
import GalleryModel
import GallerySample
import SyncKitUI

/// Where the library comes from: this device, or the samples.
enum LibrarySource: Sendable {
    case synced(SyncedLibraryOpener)
    case sample(Sample)

    enum Sample { case filled, faces, similar, manySimilar, looking, notices, new }

    /// A library, and what the shared sync screens need from it.
    struct Opened: Sendable {
        let library: any Library
        let sync: any SyncService
        /// Whether the first launch comes first.
        var isNew = false
        /// Runs when the person is done with the first launch.
        var begin: @Sendable () async -> Void = {}
        /// Says that something changed here, so that it's time to sync.
        var edits = AsyncStream<Void> { $0.finish() }
    }

    func open() async throws -> Opened {
        switch self {
        case .synced(let opener):
            let library = try await opener.open()
            return await Opened(
                library: library, sync: LibrarySync(library), isNew: library.isNew(), begin: { await library.begin() },
                edits: library.edits)
        case .sample(let sample):
            let isNew = sample == .new
            let similar =
                switch sample {
                case .similar: 4
                case .manySimilar: 500
                default: 0
                }
            let library = SampleLibrary(
                filled: !isNew, findsFaces: sample == .faces, similar: similar, isLooking: sample == .looking,
                render: Renderer.jpeg)
            let sync = try await SampleSync(library, isOn: !isNew, hasNews: sample == .notices)
            return Opened(library: library, sync: sync, isNew: isNew)
        }
    }

    /// Moves a library aside that can't be opened, so that the next one starts
    /// empty.
    func moveAside() async throws { if case .synced(let opener) = self { try await opener.moveAside() } }
}
