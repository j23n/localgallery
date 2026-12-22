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

    init(opener: any LibraryOpener) { self.opener = opener }

    var library: LibraryModel? {
        if case .open(let library) = phase { library } else { nil }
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

    func show(_ library: any Library) { phase = .open(LibraryModel(library)) }

    func openSample() async {
        opener = Libraries.sample()
        await open()
    }
}
