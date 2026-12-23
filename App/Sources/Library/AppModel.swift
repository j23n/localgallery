import Foundation
import GalleryModel
import GalleryWidgets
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
    /// Opens the import from Apple Photos as soon as there's a library.
    var opensPhotosImport = Launch.importStep != nil
    /// The import into the open library, once its window was open.
    private(set) var photosImport: PhotosImport?
    /// A photo is on a black screen, where the iPhone's clock would be black too.
    var isOnBlack = false
    /// Where a click on a widget leads, until the library shows it.
    var link: WidgetLink?
    @ObservationIgnored private var widgets: WidgetPublisher?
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
        widgets?.refresh()
        try? await library?.library.sync()
        await widgets?.finish()
    }

    func show(_ library: any Library) {
        phase = .open(LibraryModel(library))
        #if os(macOS)
            uploading?.cancel()
            uploading = Task { await UploadActivity().follow(library) }
        #endif
        widgets?.stop()
        widgets = Libraries.widgets(for: opener).map { WidgetPublisher(library, in: $0) }
        photosImport = Libraries.outside(for: library).map { PhotosImport(from: $0, into: library) }
    }

    func openSample() async {
        opener = Libraries.sample()
        await open()
    }
}
