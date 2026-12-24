import Foundation
import GalleryModel
import GalleryWidgets
import Observation
import SyncKitUI

/// Opens the library and holds it while the app runs.
@MainActor @Observable
final class AppModel {
    enum Phase {
        case opening
        case firstLaunch
        case open(LibraryModel)
        case failed(any Error)
    }

    private(set) var phase = Phase.opening
    /// Runs sync for the open library, and is what the shared screens show.
    private(set) var syncing: SyncModel?
    /// Whether there's a place to sync with. A build without a team has none.
    private(set) var canSync = false
    /// Shows the file picker.
    var isImporting = false
    #if os(iOS)
        var showsSettings = false
    #endif
    /// Opens the import from Apple Photos as soon as there's a library.
    var opensPhotosImport = Launch.importStep != nil
    /// The import into the open library, once its window was open.
    private(set) var photosImport: PhotosImport?
    /// A photo is on a black screen, where the iPhone's clock would be black too.
    var isOnBlack = false
    /// Where a click on a widget leads, until the library shows it.
    var link: WidgetLink?
    @ObservationIgnored private let source: LibrarySource
    @ObservationIgnored private var opened: LibrarySource.Opened?
    @ObservationIgnored private var widgets: WidgetPublisher?
    @ObservationIgnored private var following: Task<Void, Never>?
    private var hasStarted = false
    #if os(macOS)
        private var uploading: Task<Void, Never>?
        /// The Mac syncs while the app runs, also without a window.
        @ObservationIgnored private var isActive = true
    #else
        @ObservationIgnored private var isActive = false
    #endif

    init(source: LibrarySource) { self.source = source }

    var library: LibraryModel? {
        if case .open(let library) = phase { library } else { nil }
    }

    /// Whether photos can be added. A device that just joined reads the library
    /// first.
    var canAdd: Bool { library != nil && syncing?.isGettingLibrary != true }

    /// Whether the switch that takes this device offline has a meaning.
    var canGoOffline: Bool {
        if case .synced = source { Libraries.usesFolder } else { false }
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
            let opened = try await source.open()
            self.opened = opened
            let model = SyncModel(app: Libraries.info, service: opened.sync, defaults: Libraries.answers(for: source))
            syncing = model
            canSync = await opened.sync.hasStore
            following?.cancel()
            following = Task {
                await model.start()
                model.setActive(isActive)
                for await _ in opened.edits { model.requestSync() }
            }
            if opened.isNew { phase = .firstLaunch } else { show(opened.library) }
        } catch {
            phase = .failed(error)
        }
    }

    /// The person is done with the first launch: they start a library here, or
    /// joined one.
    func begin() async {
        guard case .firstLaunch = phase, let opened else { return }
        await opened.begin()
        show(opened.library)
    }

    /// Goes on without the library here, whose key is missing.
    func startAgain() async {
        do {
            try await source.moveAside()
            await open()
        } catch {
            phase = .failed(error)
        }
    }

    /// The app came to the front, or left it.
    func setActive(_ isActive: Bool) {
        guard self.isActive != isActive else { return }
        self.isActive = isActive
        syncing?.setActive(isActive)
        if isActive { widgets?.refresh() }
    }

    /// Syncs when iCloud says that there's something new, or while the app is
    /// away. Returns once the files are there too, and whether all went well.
    /// The sync screens say what didn't.
    @discardableResult
    func sync() async -> Bool {
        await start()
        widgets?.refresh()
        var isDone = true
        if let syncing, let opened {
            // One that runs already may be past what this one is about.
            while syncing.isSyncing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            await syncing.sync()
            do { try await opened.library.transfer() } catch { isDone = false }
        }
        await widgets?.finish()
        return isDone
    }

    private func show(_ library: any Library) {
        phase = .open(LibraryModel(library, addressBook: Libraries.addressBook(for: source)))
        #if os(macOS)
            uploading?.cancel()
            if let syncing { uploading = Task { await UploadActivity().follow(library, syncing) } }
        #endif
        widgets?.stop()
        widgets = Libraries.widgets(for: source).map { WidgetPublisher(library, in: $0) }
        photosImport = Libraries.outside(for: library).map { PhotosImport(from: $0, into: library) }
    }
}
