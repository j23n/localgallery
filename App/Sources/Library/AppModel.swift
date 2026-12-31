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
    private var changedEditors: [EditorModel] = []
    /// The ones that would lose something if the app quit.
    var unsavedEditors: [EditorModel] { changedEditors.filter(\.isUnsaved) }
    @ObservationIgnored private let source: LibrarySource
    @ObservationIgnored private var opened: LibrarySource.Opened?
    /// Whether all of the library is open. Before, it shows what it was left with.
    private var isOpen = false
    @ObservationIgnored private var widgets: WidgetPublisher?
    /// Where this device keeps what the person answered.
    @ObservationIgnored private var answers = UserDefaults.standard
    @ObservationIgnored private var following: Task<Void, Never>?
    private var starting: Task<Void, Never>?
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
    var canAdd: Bool { library != nil && isOpen && syncing?.isGettingLibrary != true }

    /// Whether this is the person's own library, which syncs, and no sample.
    var isSynced: Bool { if case .synced = source { library != nil } else { false } }

    /// Whether the switch that takes this device offline has a meaning.
    var canGoOffline: Bool {
        if case .synced = source { Libraries.usesFolder } else { false }
    }

    /// Something was changed in an editor. It counts until the editor closes, or a
    /// slider on its way over the start would close it.
    func editorChanged(_ editor: EditorModel) {
        if !changedEditors.contains(where: { $0 === editor }) { changedEditors.append(editor) }
    }
    func editorClosed(_ editor: EditorModel) { changedEditors.removeAll { $0 === editor } }

    /// Returns whether all changes in the open editors are saved.
    func saveEdits() async -> Bool {
        guard let library else { return unsavedEditors.isEmpty }
        for editor in unsavedEditors {
            guard await editor.save(to: library) else { return false }
        }
        return true
    }

    /// Opens the library once, however many windows there are. Returns once
    /// it's open.
    func start() async {
        let starting = starting ?? Task { await open() }
        self.starting = starting
        await starting.value
    }

    func open() async {
        phase = .opening
        isOpen = false
        let start = ContinuousClock.now
        func log(_ what: String) {
            let time = Int(start.duration(to: .now) / .milliseconds(1))
            Self.log.info("\(what, privacy: .public) after \(time) ms")
        }
        answers = Libraries.answers(for: source)
        if let library = await source.openAsLeft() {
            await show(library)
            log("Showed the library as it was left")
        }
        do {
            let opened = try await source.open()
            log("The library is open")
            self.opened = opened
            isOpen = true
            let model = SyncModel(app: Libraries.info, service: opened.sync, defaults: answers)
            syncing = model
            following?.cancel()
            following = Task {
                await model.start()
                model.setActive(isActive)
                for await _ in opened.edits { model.requestSync() }
            }
            if opened.isNew { return phase = .firstLaunch }
            if library == nil { await show(opened.library) }
            log("The screens have it")
            startWork()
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
        startWork()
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

    /// Returns once the changes are made that the person began, also those that
    /// wait for the library to open and those that follow from them.
    func finishChanges() async {
        await source.finishChanges()
        // A change may be on its way to the count, after a tap or after another one.
        repeat { try? await Task.sleep(for: .milliseconds(20)) } while (library?.changing ?? 0) > 0 && !Task.isCancelled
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
            if !isActive {
                BackgroundSync.finish {
                    await self.finishChanges()
                    await self.leave()
                }
            }
        #endif
        guard isActive else { return }
        widgets?.refresh()
        library?.inPeople.refresh()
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
        await library?.inPeople.finish()
        #if os(iOS)
            // The system may stop the app now, and the next start shows this.
            if !isActive { await leave() }
        #endif
        return isDone
    }

    private func copyNewPhotos() {
        guard let newPhotos else { return }
        Task { await newPhotos.copy() }
    }

    private func show(_ library: any Library) async {
        self.library?.inPeople.stop()
        let model = LibraryModel(
            library, addressBook: Libraries.addressBook(for: source),
            inPeople: PeopleModel(Libraries.peopleApp(for: source), defaults: answers), orders: SortOrders(answers))
        await model.prepare()
        await model.inPeople.read()
        photosImport = Libraries.outside(for: library).map { PhotosImport(from: $0, into: library, defaults: answers) }
        newPhotos = Libraries.newPhotos(for: library).map {
            NewPhotos(from: $0, into: library, defaults: answers, canAdd: { [weak self] in self?.canAdd == true })
        }
        phase = .open(model)
    }

    /// Starts what goes on beside the screens, once the library is open.
    private func startWork() {
        guard let model = library else { return }
        let library = model.library
        model.hasOpened()
        #if os(macOS)
            uploading?.cancel()
            if let syncing { uploading = Task { await UploadActivity().follow(library, syncing) } }
        #endif
        widgets?.stop()
        widgets = Libraries.widgets(for: source).map { WidgetPublisher(library, in: $0) }
        files?.stop()
        files = Libraries.files(for: source, library, answers)
        model.inPeople.follow(library)
        if Launch.usesPeople { Task { await model.inPeople.turnOn() } }
        if Launch.showsInFiles { Task { [files] in await files?.turnOn() } }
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
