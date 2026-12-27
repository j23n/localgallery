import Foundation
import GalleryModel
import GalleryWidgets
import Observation
import OSLog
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
    /// Shows the file picker.
    var isImporting = false
    #if os(iOS)
        var showsSettings = false
    #else
        var settingsTab = SettingsWindow.Page.general
    #endif
    /// Opens the activity window as soon as there's a library.
    var opensActivity = Launch.importStep != nil || Launch.showsActivity
    /// What the activity window shows. Nil for the first there is.
    var activityTopic = Launch.importStep == nil ? Launch.activityTopic : .applePhotos
    /// The import into the open library.
    private(set) var photosImport: PhotosImport?
    /// Copies new photos from Apple Photos, on iPhone and iPad.
    private(set) var newPhotos: NewPhotos?
    /// Shows photos in the Files app, on iPhone and iPad.
    private(set) var files: PhotosInFiles?
    /// A photo is on a black screen, where the iPhone's clock would be black too.
    var isOnBlack = false
    /// Where a click on a widget leads, until the library shows it.
    var link: WidgetLink?
    /// The link, once the library can show it. That closes an open editor, so it
    /// waits for one with changes.
    var linkToShow: WidgetLink? { changedEditors.isEmpty ? link : nil }
    /// The open editors where something was changed.
    private var changedEditors: Set<ObjectIdentifier> = []
    @ObservationIgnored private let source: LibrarySource
    @ObservationIgnored private var opened: LibrarySource.Opened?
    @ObservationIgnored private var widgets: WidgetPublisher?
    /// Where this device keeps what the person answered.
    @ObservationIgnored private var answers = UserDefaults.standard
    @ObservationIgnored private var following: Task<Void, Never>?
    private var hasStarted = false
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "opening")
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

    /// Something was changed in an editor. It counts until the editor closes, or a
    /// slider on its way over the start would close it.
    func editorChanged(_ editor: EditorModel) { changedEditors.insert(ObjectIdentifier(editor)) }
    func editorClosed(_ editor: EditorModel) { changedEditors.remove(ObjectIdentifier(editor)) }

    /// Opens the library once, however many windows there are.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await open()
    }

    func open() async {
        phase = .opening
        let start = ContinuousClock.now
        do {
            let opened = try await source.open()
            let read = ContinuousClock.now
            self.opened = opened
            answers = Libraries.answers(for: source)
            let model = SyncModel(app: Libraries.info, service: opened.sync, defaults: answers)
            syncing = model
            following?.cancel()
            following = Task {
                await model.start()
                model.setActive(isActive)
                for await _ in opened.edits { model.requestSync() }
            }
            if opened.isNew { return phase = .firstLaunch }
            await show(opened.library)
            let (all, library) = (start.duration(to: .now) / .milliseconds(1), start.duration(to: read) / .milliseconds(1))
            Self.log.info("Opened in \(Int(all)) ms, of that \(Int(library)) ms for the library")
        } catch {
            phase = .failed(error)
        }
    }

    /// The person is done with the first launch: they start a library here, or
    /// joined one.
    func begin() async {
        guard case .firstLaunch = phase, let opened else { return }
        await opened.begin()
        await show(opened.library)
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

    /// The app may stop soon. Returns once the next start has what it needs to
    /// be quick.
    func leave() async { await opened?.leave() }

    /// The app came to the front, or left it.
    func setActive(_ isActive: Bool) {
        guard self.isActive != isActive else { return }
        self.isActive = isActive
        syncing?.setActive(isActive)
        #if os(iOS)
            if !isActive { BackgroundSync.finish { await self.leave() } }
        #endif
        guard isActive else { return }
        widgets?.refresh()
        copyNewPhotos()
    }

    /// Syncs when a push says that there's something new, or while the app is
    /// away. Returns once the files are there too, and whether all went well.
    /// The sync screens say what didn't.
    /// - Parameter copies: whether new photos from Apple Photos come first.
    @discardableResult
    func sync(copies: Bool = true) async -> Bool {
        await start()
        widgets?.refresh()
        if copies { await newPhotos?.copy() }
        var isDone = true
        if let syncing, let opened {
            // One that runs already may be past what this one is about.
            while syncing.isSyncing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            await syncing.sync()
            do { try await opened.library.transfer() } catch { isDone = false }
            if isDone { await newPhotos?.findDeletable() }
        }
        await widgets?.finish()
        await files?.finish()
        return isDone
    }

    private func copyNewPhotos() {
        guard let newPhotos else { return }
        Task { await newPhotos.copy() }
    }

    private func show(_ library: any Library) async {
        let model = LibraryModel(library, addressBook: Libraries.addressBook(for: source), orders: SortOrders(answers))
        await model.prepare()
        phase = .open(model)
        #if os(macOS)
            uploading?.cancel()
            if let syncing { uploading = Task { await UploadActivity().follow(library, syncing) } }
        #endif
        widgets?.stop()
        widgets = Libraries.widgets(for: source).map { WidgetPublisher(library, in: $0) }
        files?.stop()
        files = Libraries.files(for: source, library, answers)
        if Launch.showsInFiles { Task { [files] in await files?.turnOn() } }
        photosImport = Libraries.outside(for: library).map { PhotosImport(from: $0, into: library, defaults: answers) }
        newPhotos = Libraries.newPhotos(for: library).map {
            NewPhotos(from: $0, into: library, defaults: answers, canAdd: { [weak self] in self?.canAdd == true })
        }
        if Launch.copiesNewPhotos, let newPhotos {
            Task {
                await newPhotos.turnOn()
                await newPhotos.setOffersToDelete(true)
            }
        } else if isActive {
            copyNewPhotos()
        }
    }
}
