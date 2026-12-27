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
    private var library: SyncedLibrary?

    public init(_ configuration: LibraryConfiguration) { self.configuration = configuration }

    /// Throws SyncKit's own errors, which the shared screens explain.
    public func open() async throws -> SyncedLibrary {
        if let library { return library }
        let engine = try SyncEngine(app: Layout.app, folder: configuration.folder, store: configuration.store, secrets: configuration.secrets,
                                    deviceName: configuration.deviceName, deviceKind: SyncedLibrary.text(configuration.deviceKind),
                                    usesEnclave: configuration.usesEnclave, clock: configuration.now)
        let new = try await SyncedLibrary(engine: engine, configuration: configuration)
        library = new
        await new.startLoop()
        return new
    }

    /// Moves a library aside that can't be opened, because its key is missing.
    /// The next one starts empty.
    public func moveAside() throws {
        guard library == nil else { return }
        let folder = configuration.folder, name = folder.lastPathComponent + " " + UUID().uuidString
        let aside = folder.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.moveItem(at: folder, to: aside)
        try? FileManager.default.moveItem(at: DeviceNotes.file(of: folder), to: DeviceNotes.file(of: aside))
        try? FileManager.default.removeItem(at: KeptCatalog.file(of: folder))
    }
}
