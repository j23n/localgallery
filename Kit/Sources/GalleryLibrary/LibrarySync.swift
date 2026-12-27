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
        return [SyncStoragePart("Pictures of faces", files: [SealedShelf.folder(of: folder)]), SyncStoragePart("Index for a quick start", files: [KeptCatalog.file(of: folder), KeptState.file(of: folder)])]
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

    public func transfer() async throws { try await library.transferFiles() }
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
        let videos = catalog.photos.values.count { $0.photo.kind == .video }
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
        var known: Set<BlobReference> = []
        return catalog.photos.values.reduce(0) { sum, entry in entry.blobs.values.reduce(sum) { known.insert($1).inserted ? $0 + Int64($1.size) : $0 } }
    }

    /// What the person calls it.
    func title(of id: DocumentID) -> String? {
        let key = id.description
        return catalog.albums[key]?.album.name ?? catalog.people[key]?.person.name ?? catalog.photos[key]?.photo.name
    }

    func transfers() -> SyncTransfers { SyncTransfers(uploadsLeft: waiting?.count ?? 0, download: fetching) }
}
