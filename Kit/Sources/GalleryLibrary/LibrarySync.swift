import Foundation
import GalleryModel
import SyncKit
import SyncKitUI

/// What SyncKit's shared screens need from the library. Their ``SyncModel``
/// runs sync through it.
public struct LibrarySync: SyncService {
    let library: SyncedLibrary

    public init(_ library: SyncedLibrary) { self.library = library }

    public var engine: SyncEngine { library.engine }
    public var cloud: CloudKitObjectStore? { library.configuration.cloud as? CloudKitObjectStore }
    public var places: SyncPlaceStore? { library.configuration.places }

    /// A library that syncs already counts as having a store, even when this
    /// build can't use it. Then sync says that it can't be reached.
    public var hasStore: Bool {
        get async {
            if library.configuration.hasStore { return true }
            return await engine.phase != .off
        }
    }

    /// The pictures of faces are in a folder next to SyncKit's.
    public func ownStorage() async -> [SyncStoragePart] {
        let folder = library.configuration.folder
        return [SyncStoragePart("Pictures of faces", files: [SealedShelf.folder(of: folder)]), SyncStoragePart("Index for a quick start", files: [CatalogIndex.folder(of: folder), KeptState.file(of: folder)])]
    }

    public func contents() async -> SyncContents? { await library.contents() }
    public func title(of id: SyncKit.EntityID) async -> String? { await library.title(of: id) }
    public func apply(_ report: SyncReport) async throws { try await library.apply(report) }

    public func reload() async throws {
        await library.letGo()
        try await library.load()
    }

    /// New files start on their way each time, also while older ones still go
    /// up.
    public func sync() async throws -> SyncReport {
        let report = try await library.syncDocuments()
        if await engine.phase == .on { await library.startTransfers() }
        return report
    }

    /// Throws at once while files wait for another connection, and the screens
    /// say why. What comes down goes on: ``sync()`` started it.
    public func transfer() async throws {
        try await checkConnection()
        // It may change meanwhile, and downloads can take hours.
        await library.uploads.finish()
        try await checkConnection()
        try await library.transferFiles()
        try await checkConnection()
    }

    private func checkConnection() async throws {
        let status = await library.status
        guard let pause = status.uploadPause, status.upload != nil else { return }
        switch pause {
        case .cellular: throw ObjectStoreError.unavailable("Uploads wait while this \(await SyncText.deviceNoun) is on cellular data or a personal hotspot")
        case .lowData: throw ObjectStoreError.unavailable("Uploads wait while Low Data Mode is on for this network")
        }
    }

    public func transfers() async -> SyncTransfers { await library.transfers() }
    public func fetchEverything() async throws { try await library.fetchEverything() }
    public func startAgain() async throws { try await library.startAgain() }

    /// The first sync comes afterwards, because it sends the whole library.
    public func start(savedCode code: RecoveryCode, besidesOthers: Bool) async throws {
        try await engine.start(savedCode: code, besidesOthers: besidesOthers, syncs: false)
        await library.letGo()
    }

    public func turnOff() async throws {
        try await engine.turnOff()
        await library.leaveSync()
    }

    public func cancelJoining() async {
        await engine.cancelJoining()
        await library.letGo()
    }

    /// None: To Review asks about photos and albums that came back.
    public func returned() async throws -> Set<SyncKit.EntityID> { [] }
}

extension SyncedLibrary {
    func contents() async -> SyncContents? {
        let videos = catalog.photos.count { $0.kind == .video }
        let parts = [(catalog.photos.count - videos, "photo"), (videos, "video"), (catalog.albums.count { $0.value.album.kind == .album }, "album"),
                     (catalog.people.count, "person")]
        let texts = parts.filter { $0.0 > 0 }.map { count, name in
            count == 1 ? "1 \(name)" : "\(count.formatted()) \(name == "person" ? "people" : name + "s")"
        }
        guard !texts.isEmpty else { return nil }
        // What sync needs only matters before it's on.
        return await SyncContents(texts.formatted(.list(type: .and)), bytes: engine.phase == .off ? size : nil)
    }

    /// The bytes of all files. Two photos may share one.
    private var size: Int64 {
        var known: Set<UInt64> = []
        return catalog.notes.values.reduce(0) { sum, note in note.files.reduce(sum) { known.insert($1.key).inserted ? $0 + $1.size : $0 } }
    }

    /// What the person calls it.
    func title(of id: DocumentID) -> String? {
        let key = id.description
        return catalog.albums[key]?.album.name ?? catalog.people[key]?.person.name ?? catalog.photo(key)?.name
    }

    func transfers() -> SyncTransfers { SyncTransfers(uploadsLeft: waiting?.count ?? 0, download: fetching) }
}
