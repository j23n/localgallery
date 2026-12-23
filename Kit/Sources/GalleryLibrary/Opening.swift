import Foundation
import GalleryModel
import SyncKit

/// Where a library is and what it needs from the app.
public struct LibraryConfiguration: Sendable {
    /// This device's own copy, encrypted.
    public var folder: URL
    /// Where the sealed objects go that the devices share.
    public var store: any ObjectStore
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
    /// Whether this device's signing keys are made in the Secure Enclave.
    public var usesEnclave = true
    /// How long to wait between two syncs.
    public var syncInterval: Duration = .seconds(5)
    /// How long to wait before looking again for the other device's answer.
    public var pollInterval: Duration = .seconds(1)
    /// How much room an import from another app leaves on the disk.
    public var reservedSpace: Int64 = 10_000_000_000
    /// How much room there is where a folder is, or nil when nobody knows.
    var freeSpace: @Sendable (URL) -> Int64? = { Exporter.freeSpace(at: $0) }
    var now: @Sendable () -> Date = { Date() }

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
    }
}

/// Opens this device's library, or sets one up.
public actor SyncedLibraryOpener: LibraryOpener {
    private let configuration: LibraryConfiguration
    private var engine: SyncEngine?
    private var library: SyncedLibrary?
    private var code: SyncKit.PairingCode?

    public init(_ configuration: LibraryConfiguration) { self.configuration = configuration }

    private func openEngine() throws -> SyncEngine {
        if let engine { return engine }
        do {
            let new = try SyncEngine(app: Layout.app, folder: configuration.folder, store: configuration.store, secrets: configuration.secrets,
                                     deviceName: configuration.deviceName, deviceKind: SyncedLibrary.text(configuration.deviceKind),
                                     usesEnclave: configuration.usesEnclave, clock: configuration.now)
            engine = new
            return new
        } catch { throw LibraryError.failed(SyncedLibrary.sentence(error)) }
    }

    public func open() async throws -> (any Library)? {
        if let library { return library }
        let engine = try openEngine()
        guard await engine.phase != .off else { return nil }
        return try await begin(engine)
    }

    private func begin(_ engine: SyncEngine) async throws -> SyncedLibrary {
        // This device may have joined again, or joined another library.
        await library?.stop()
        let new = try await SyncedLibrary(engine: engine, configuration: configuration)
        library = new
        await new.startSyncing()
        return new
    }

    public func newRecoveryCode() async -> String { RecoveryCode().text }

    public func startEmpty(savedCode: String) async throws -> any Library {
        guard let code = RecoveryCode(savedCode) else { throw LibraryError.wrongCode }
        let engine = try openEngine()
        do { try await engine.start(savedCode: code) } catch {
            // Once the vault is there, only the first sync failed.
            guard await engine.phase == .on else { throw LibraryError.failed(SyncedLibrary.sentence(error)) }
        }
        return try await begin(engine)
    }

    public func requestToJoin(code text: String) async throws -> String {
        guard let code = SyncKit.PairingCode(text, app: Layout.app.id) else { throw LibraryError.wrongCode }
        let engine = try openEngine()
        try await library?.fetchAllForOtherLibrary()
        self.code = code
        return try await joining {
            try await engine.requestToJoin(with: code, keepingEdits: true)
            while true {
                if case .confirm(let number) = try await engine.continueJoining(with: code) { return number }
                try await Task.sleep(for: configuration.pollInterval)
            }
        }
    }

    public func confirmJoin() async throws -> any Library {
        guard let code else { throw LibraryError.expired }
        let engine = try openEngine()
        try await joining {
            try await engine.confirmJoining(with: code)
            while try await engine.continueJoining(with: code) != .joined { try await Task.sleep(for: configuration.pollInterval) }
            // It can edit once it has read what the library had when it came.
            while await engine.phase != .on {
                _ = try await engine.sync()
                if await engine.phase != .on { try await Task.sleep(for: configuration.pollInterval) }
            }
        }
        self.code = nil
        return try await begin(engine)
    }

    private func joining<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch is CancellationError {
            await engine?.cancelJoining()
            throw CancellationError()
        } catch SyncError.codeExpired { throw LibraryError.expired } catch SyncError.untrusted { throw LibraryError.wrongCode } catch let error as LibraryError {
            throw error
        } catch { throw LibraryError.failed(SyncedLibrary.sentence(error)) }
    }

    public func recover(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws -> any Library {
        let engine = try openEngine()
        do { try await engine.recoverLibrary(code: code, list: list, acceptingLosses: acceptingLosses) } catch is CancellationError {
            throw CancellationError()
        } catch let error as LibraryError { throw error } catch SyncError.wrongCode { throw LibraryError.wrongCode } catch {
            throw LibraryError.failed(SyncedLibrary.sentence(error))
        }
        return try await begin(engine)
    }
}
