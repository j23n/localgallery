import Foundation
import GalleryModel
import Observation

/// Opens the library and holds it while the app runs.
@MainActor @Observable
final class AppModel {
    enum Phase {
        case opening
        case firstLaunch
        case open(LibraryModel)
        case failed(String)
    }

    private(set) var phase = Phase.opening
    private(set) var opener: any LibraryOpener
    /// Shows the file picker.
    var isImporting = false
    /// A photo is on a black screen, where the iPhone's clock would be black too.
    var isOnBlack = false
    private var hasStarted = false
    #if os(macOS)
        private var uploading: Task<Void, Never>?
    #endif

    init(opener: any LibraryOpener) { self.opener = opener }

    var library: LibraryModel? {
        if case .open(let library) = phase { library } else { nil }
    }

    /// Opens the library once, however many windows there are.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await open()
    }

    func open() async {
        phase = .opening
        do {
            if let library = try await opener.open() {
                show(library)
            } else {
                phase = .firstLaunch
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Syncs when iCloud says that there's something new, or the app comes back.
    /// What goes wrong is in the library's state.
    func sync() async {
        await start()
        try? await library?.library.sync()
    }

    func show(_ library: any Library) {
        phase = .open(LibraryModel(library))
        #if os(macOS)
            uploading?.cancel()
            uploading = Task { await UploadActivity().follow(library) }
        #endif
    }

    func openSample() async {
        opener = Libraries.sample()
        await open()
    }
}
