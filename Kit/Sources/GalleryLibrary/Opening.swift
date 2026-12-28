import Foundation
import GalleryModel
import SyncKit

/// Where a library is and what it needs from the app.
public struct LibraryConfiguration: Sendable {
    /// This device's own copy, encrypted.
    public var folder: URL
    /// Where the sealed objects go that the devices share.
    public var store: any ObjectStore
    /// The store in iCloud, in an app that is signed for it. ``store`` uses it
    /// until the person chooses another place.
    var cloud: (any CloudStore)?
    public var secrets: any SecretStore
    public var deviceName: String
    public var deviceKind: Device.Kind
    public var reader: any MediaReader
    public var renderer: PictureRenderer
    /// Finds tags; nil finds none on this device.
    public var tagger: (any PhotoTagger)?
    /// Finds faces; nil finds none on this device.
    public var faceFinder: (any FaceFinder)?
    /// Whether every original is kept on this device until the person says
    /// otherwise. If not, it fetches one when it's opened.
    public var keepsOriginals: Bool
    /// The bytes that the library leaves free for everything else.
    var reserve: Int64 = 5_000_000_000
    /// The app's version. After an update, the library reads everything once
    /// more, because it may read it in another way.
    public var version = ""
    /// Whether this device's signing keys are made in the Secure Enclave.
    public var usesEnclave = true
    /// How much room an import from another app leaves on the disk.
    public var reservedSpace: Int64
    /// How much room there is where a folder is, or nil when nobody knows.
    var freeSpace: @Sendable (URL) -> Int64? = { Exporter.freeSpace(at: $0) }
    var now: @Sendable () -> Date = { Date() }
    /// Why the device shouldn't look at photos now. Nil when it may.
    var lookPause: @Sendable () -> LookPause? = { SyncedLibrary.systemPause }
    /// What the device is connected to, now and after each change.
    var connection: @Sendable () -> AsyncStream<Connection> = { SyncedLibrary.systemConnection }

    public init(folder: URL, store: any ObjectStore, secrets: any SecretStore, deviceName: String, deviceKind: Device.Kind,
                reader: any MediaReader, renderer: @escaping PictureRenderer, tagger: (any PhotoTagger)? = nil, faceFinder: (any FaceFinder)? = nil,
                keepsOriginals: Bool? = nil) {
        self.folder = folder
        self.store = store
        self.secrets = secrets
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.reader = reader
        self.renderer = renderer
        self.tagger = tagger
        self.faceFinder = faceFinder
        self.keepsOriginals = keepsOriginals ?? (deviceKind == .mac)
        reservedSpace = deviceKind == .mac ? 10_000_000_000 : 2_000_000_000
    }
}

/// Opens this device's library, which is empty at first. It syncs once the
/// person turns that on (``LibrarySync``).
public actor SyncedLibraryOpener {
    private let configuration: LibraryConfiguration
    private var engine: SyncEngine?
    private var opening: Task<SyncedLibrary, any Error>?
    /// Whether all of the library is open.
    private(set) var isOpen = false
    /// The last of the changes that the person made before it was open.
    private var lastWaiting: Task<Void, Never>?
    private var waitingCount = 0

    public init(_ configuration: LibraryConfiguration) { self.configuration = configuration }

    /// Throws SyncKit's own errors, which the shared screens explain.
    public func open() async throws -> SyncedLibrary {
        let opening = opening ?? Task { [configuration] in
            let library = try await SyncedLibrary(engine: openEngine(), configuration: configuration)
            await library.startLoop()
            return library
        }
        self.opening = opening
        do {
            let library = try await opening.value
            isOpen = true
            return library
        } catch {
            // The next time it may work.
            if self.opening == opening { self.opening = nil }
            throw error
        }
    }

    /// Makes a change once the library is open. Those from before then come one
    /// after another, as the person made them.
    func perform(_ change: LibraryChange) async throws {
        if isOpen, waitingCount == 0 { return try await open().perform(change) }
        let change = Task { [lastWaiting] in
            await lastWaiting?.value
            try await open().perform(change)
        }
        lastWaiting = Task { _ = await change.result }
        waitingCount += 1
        defer { waitingCount -= 1 }
        try await change.value
    }

    /// Returns once the changes are made that wait for the library to open. The
    /// person may leave the app before that.
    public func finishChanges() async { await lastWaiting?.value }

    /// The library as the person left it, and the rest of it opens behind that
    /// (``open()``). It takes a moment, however large the library is.
    /// - Returns: nil when nobody left one here, or it can't be opened.
    public func openAsLeft() async -> OpeningLibrary? {
        guard let shelf = try? SealedShelf(of: configuration.folder, secrets: configuration.secrets),
              let state = await KeptState.read(from: KeptState.file(of: configuration.folder), key: shelf.key),
              !(state.photos.isEmpty && state.albums.isEmpty && state.people.isEmpty),
              let engine = try? openEngine() else { return nil }
        return OpeningLibrary(state, engine: engine, shelf: shelf, opener: self)
    }

    private func openEngine() throws -> SyncEngine {
        if let engine { return engine }
        let new = try SyncEngine(app: Layout.app, folder: configuration.folder, store: configuration.store, secrets: configuration.secrets,
                                 deviceName: configuration.deviceName, deviceKind: SyncedLibrary.text(configuration.deviceKind),
                                 usesEnclave: configuration.usesEnclave, clock: configuration.now)
        engine = new
        return new
    }

    /// Moves a library aside that can't be opened, because its key is missing.
    /// The next one starts empty.
    public func moveAside() async throws {
        guard opening == nil else { return }
        await engine?.close()
        engine = nil
        let folder = configuration.folder, name = folder.lastPathComponent + " " + UUID().uuidString
        let aside = folder.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.moveItem(at: folder, to: aside)
        try? FileManager.default.moveItem(at: DeviceNotes.file(of: folder), to: DeviceNotes.file(of: aside))
        for file in [CatalogIndex.folder(of: folder), KeptState.file(of: folder)] { try? FileManager.default.removeItem(at: file) }
    }
}
