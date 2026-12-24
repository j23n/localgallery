import Automerge
import Crypto
import Foundation
import GalleryModel
import SyncKit

/// The library on SyncKit. Its documents are the truth; the state for the
/// screens is worked out from them and kept in memory.
public actor SyncedLibrary: Library {
    let engine: SyncEngine
    let configuration: LibraryConfiguration
    var catalog = Catalog()
    var status = SyncStatus()
    /// Names of the devices that made changes, by ID.
    private var names: [String: (name: String, kind: Device.Kind)] = [:]
    private var quiet: Set<String> = []

    nonisolated let broadcast = Broadcast()
    private nonisolated let temporary: URL

    private var loop: Task<Void, Never>?
    private var sleeper: Task<Void, any Error>?
    /// Set when something changed since the last sync began.
    private var isAwake = false
    /// What went wrong last, with the sync and with the files.
    private var syncFailure: String?
    var transferFailures = TransferFailures()
    private var isSubscribed = false
    let uploads = Repeating(), downloads = Repeating(), looking = Repeating(), sorting = Repeating()
    /// Photos that a look failed on, until the app starts again.
    var unreadable: Set<String> = []
    let sorter = FaceSorting()
    /// Whether something about faces changed since they were sorted.
    var isUnsorted = false
    /// The last import from another app, until it has ended.
    var lastImport: Task<Void, Never>?
    /// How many syncs have ended, whether they worked or not.
    private var syncs = 0
    /// What there was to upload when the upload began.
    var uploadTotal: Int64 = 0
    /// Files that haven't all gone up. Nil until the first look.
    var waiting: Set<BlobReference>?
    /// When a file was last read, so that nothing deletes it meanwhile.
    var readAt: [BlobReference: Date] = [:]
    /// The code that this device shows, and when it began to.
    var offer: (code: SyncKit.PairingCode, at: Date)?
    var requests: [String: SyncKit.JoinRequest] = [:]
    var notes: DeviceNotes
    /// Another vault in the same store, which the last sync found.
    var otherVault: String?

    init(engine: SyncEngine, configuration: LibraryConfiguration) async throws {
        self.engine = engine
        self.configuration = configuration
        notes = DeviceNotes(of: configuration.folder)
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("LocalGallery-" + UUID().uuidString)
        try await load()
    }

    // MARK: State

    public nonisolated func updates() -> AsyncStream<LibraryState> { broadcast.stream() }

    /// Reads every document. What other devices changed before is in there.
    func load() async throws {
        let report = try await engine.unhandledChanges()
        let known = (Array(catalog.photos.keys) + catalog.albums.keys + catalog.people.keys + catalog.prints.keys).compactMap { DocumentID($0) }
        for id in try await Set(engine.entities()).union(known) { try await read(id) }
        try await handled(report)
        await publish()
    }

    /// Everything but the new recovery code, which the person hears of first.
    private func handled(_ report: SyncReport) async throws {
        guard !report.changed.isEmpty else { return }
        var report = report
        report.recoveryCodeChanged = false
        try await engine.handled(report)
    }

    private func read(_ id: DocumentID) async throws {
        let key = id.description
        switch id.kind {
        case Layout.photo:
            var entry = try await engine.read(id) { PhotoEntry(id, $0) } ?? nil
            if entry?.mayHaveBeenErased == true, let erasure = try await engine.revival(of: id) { entry?.noteErasure(erasure) }
            if entry?.people != catalog.photos[key]?.people || (entry?.photo.trashed == nil) != (catalog.photos[key]?.photo.trashed == nil) { isUnsorted = true }
            catalog.photos[key] = entry
        case Layout.album:
            var entry = try await engine.read(id) { AlbumEntry(id, $0) } ?? nil
            if entry != nil, let revival = try await engine.revival(of: id) { entry?.noteDeletion(revival) }
            catalog.albums[key] = entry
        case Layout.prints:
            catalog.prints[key] = try await engine.read(id) { FacePrints($0) } ?? nil
            isUnsorted = true
        case Layout.person:
            isUnsorted = true
            catalog.people[key] = try await engine.read(id) { PersonEntry(id, $0) } ?? nil
        case Layout.library where id == Layout.main:
            catalog.library = try await engine.read(id) { LibraryEntry($0) } ?? LibraryEntry()
            isUnsorted = true
        default: break
        }
        lookForFiles(of: key)
    }

    /// Notes which files of a photo are on this device. To ask the disk about
    /// every photo after every change would take seconds in a large library.
    func lookForFiles(of photo: String) {
        guard var entry = catalog.photos[photo] else { return }
        entry.here = Set(entry.blobs.filter { engine.isOnDevice($0.value) }.keys)
        entry.photo.onDevice = []
        if entry.here.contains(PhotoEntry.blob(.thumb, entry.photo.shownEdit)) { entry.photo.onDevice.insert(.thumb) }
        if entry.here.contains(PhotoEntry.blob(.preview, entry.photo.shownEdit)) { entry.photo.onDevice.insert(.preview) }
        if entry.here.contains("original") { entry.photo.onDevice.insert(.original) }
        catalog.photos[photo] = entry
    }

    func readAgain(_ id: DocumentID) async throws { try await read(id) }

    /// Reads documents again and tells the screens.
    func refresh(_ ids: some Sequence<DocumentID>) async throws {
        for id in ids { try await read(id) }
        await publish()
    }

    func publish() async {
        var devices: [Device] = []
        for device in await engine.devices() {
            devices.append(Self.device(device, isQuiet: quiet.contains(device.id)))
        }
        await learnNames()
        var state = catalog.state(author: author)
        state.devices = devices
        status.libraryBytes = catalog.photos.values.reduce(0) { $0 + $1.photo.originalBytes }
        measure()
        state.sync = status
        let waiting = waitingForLook()
        state.tagging = Tagging(isOn: catalog.library.findsTags, waiting: waiting.tags)
        state.faceFinding = FaceFinding(isOn: catalog.library.faceRound.map { !$0.isEmpty }, waiting: waiting.faces, isPossible: configuration.faceFinder != nil)
        broadcast.send(state)
        startSorting()
    }

    private func learnNames() async {
        var unknown: Set<String> = []
        func note(_ writer: Writer?) { if let id = writer?.device, names[id] == nil { unknown.insert(id) } }
        for entry in catalog.photos.values {
            entry.editors.values.forEach(note)
            entry.contests.values.forEach { $0.writers.values.forEach(note) }
            note(entry.comeback?.by)
            note(entry.comeback?.change)
        }
        for entry in catalog.albums.values {
            note(entry.comeback?.by)
            note(entry.comeback?.change)
        }
        for entry in catalog.people.values { entry.contest?.writers.values.forEach(note) }
        for id in unknown { _ = await name(of: id) }
    }

    /// The name of a device that is or was in the library.
    func name(of device: String) async -> String? {
        if names[device] == nil, let writer = await engine.writer(device) { names[device] = (writer.name, Self.kind(writer.kind)) }
        return names[device]?.name
    }

    private func author(_ writer: Writer) -> Author {
        let known = writer.device.flatMap { names[$0] }
        return Author(device: known?.name ?? "Another device", deviceKind: known?.kind ?? .mac, date: writer.date)
    }

    static func device(_ device: SyncDevice, isQuiet: Bool = false) -> Device {
        Device(id: device.id, name: device.name, kind: kind(device.kind), isThisDevice: device.isThisDevice, lastSeen: device.lastSynced, isQuiet: isQuiet)
    }

    static func kind(_ text: String) -> Device.Kind { text == "iphone" ? .phone : text == "ipad" ? .pad : .mac }
    static func text(_ kind: Device.Kind) -> String { kind == .phone ? "iphone" : kind == .pad ? "ipad" : "mac" }

    func entry(_ id: String) throws -> PhotoEntry {
        guard let entry = catalog.photos[id] else { throw LibraryError.notFound }
        return entry
    }

    func documentID(_ text: String) throws -> DocumentID {
        guard let id = DocumentID(text) else { throw LibraryError.notFound }
        return id
    }

    // MARK: Pictures

    public func picture(of photo: String, edit: EditID?, size: PictureSize) async throws -> Data {
        let entry = try entry(photo)
        if let reference = entry.reference(size, edit) {
            try await fetchPicture(reference, of: photo)
            return try await engine.read(reference)
        }
        // A version whose pictures aren't kept: its steps make them again.
        guard let edit, let version = entry.photo.edits.first(where: { $0.id == edit }) else { throw LibraryError.notFound }
        guard let steps = version.steps else {
            guard let render = entry.blobs["render." + edit] else { throw LibraryError.notFound }
            return try await content(render, of: photo)
        }
        return try await configuration.renderer(base(entry, version.base), steps, size.longestSide)
    }

    /// The content of the picture that steps start from. Its preview will do
    /// when the original can't be fetched, so that an iPhone can edit offline.
    func base(_ entry: PhotoEntry, _ base: EditID?) async throws -> Data {
        guard let reference = entry.blobs[base.map { "render." + $0 } ?? "original"] else { throw LibraryError.notFound }
        do { return try await content(reference, of: entry.photo.id) } catch LibraryError.notReachable {
            guard let preview = entry.reference(.preview, base), engine.isOnDevice(preview) else { throw LibraryError.notReachable }
            return try await engine.read(preview)
        }
    }

    func content(_ reference: BlobReference, of photo: String) async throws -> Data {
        try await fetch(reference, of: photo)
        return try await engine.read(reference)
    }

    /// Waits for a thumbnail or a preview that isn't in the store yet. A new
    /// photo comes before its pictures, and this device may be offline.
    private func fetchPicture(_ reference: BlobReference, of photo: String) async throws {
        while true {
            let before = syncs
            do { return try await fetch(reference, of: photo) } catch LibraryError.notReachable {
                guard loop != nil else { throw LibraryError.notReachable }
            }
            // Every sync looks for what's missing.
            while syncs == before, !engine.isOnDevice(reference) { try await Task.sleep(for: .milliseconds(200)) }
            _ = try entry(photo)
        }
    }

    func fetch(_ reference: BlobReference, of photo: String) async throws {
        readAt[reference] = configuration.now()
        guard !engine.isOnDevice(reference) else { return }
        do { try await engine.download(reference) } catch is CancellationError { throw CancellationError() } catch { throw LibraryError.notReachable }
        lookForFiles(of: photo)
        await publish()
    }

    public func original(of photo: String) async throws -> URL {
        let entry = try entry(photo)
        let render = entry.photo.shown.flatMap { $0.steps == nil ? entry.blobs["render." + $0.id] : nil }
        guard let reference = render ?? entry.blobs["original"] else { throw LibraryError.notFound }
        try await fetch(reference, of: photo)
        // A folder of its own, so that the file keeps its name.
        let folder = temporary.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = entry.photo.name.replacingOccurrences(of: "/", with: "-")
        if render != nil, let type = entry.photo.shownEdit.flatMap({ entry.finished[$0] }) { name = (name as NSString).deletingPathExtension + "." + type }
        let url = folder.appendingPathComponent(name)
        try await engine.export(reference, to: url)
        return url
    }

    public func release(_ url: URL) async {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().path == temporary.path else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Sync

    /// Syncs again and again until ``close()``.
    func startSyncing() {
        guard loop == nil else { return }
        loop = Task { [weak self, interval = configuration.syncInterval] in
            while !Task.isCancelled {
                try? await self?.syncDocuments()
                await self?.startTransfers()
                await self?.startLooking()
                if let nap = await self?.nap(interval) { try? await nap.value } else if self == nil { return }
            }
        }
    }

    /// Nil when there's no time to sleep: something changed during the last
    /// sync, or the library closes.
    private func nap(_ interval: Duration) -> Task<Void, any Error>? {
        guard !isAwake, !Task.isCancelled else {
            isAwake = false
            return nil
        }
        let nap = Task { try await Task.sleep(for: interval) }
        sleeper = nap
        return nap
    }

    /// Has the loop sync now, after a change here.
    func wake() {
        isAwake = true
        sleeper?.cancel()
    }

    /// Stops syncing and lets go of the folder.
    public func close() async {
        await stop()
        await engine.close()
    }

    /// Stops syncing. Another library goes on with the engine.
    func stop() async {
        loop?.cancel()
        sleeper?.cancel()
        await loop?.value
        loop = nil
        await uploads.stop()
        await downloads.stop()
        await looking.stop()
        await sorting.stop()
        try? FileManager.default.removeItem(at: temporary)
    }

    /// Syncs, then waits until the files have gone up and come down.
    public func sync() async throws {
        try await syncDocuments()
        startTransfers()
        for transfers in [uploads, downloads] { await transfers.finish() }
        if let failure = transferFailures.first { throw LibraryError.failed(failure) }
    }

    /// Sends and reads changes. Files go apart from this, because they can take
    /// hours.
    func syncDocuments() async throws {
        isAwake = false
        defer { syncs += 1 }
        do {
            if status.phase == .off { status.phase = .syncing }
            let report = try await engine.sync()
            try await take(report)
            try await eraseOld()
            try await dropOldPrints()
            await subscribe()
            await note(report)
            syncFailure = nil
            status.question = nil
            status.lastSync = await engine.lastSynced
            await noteUploads()
            await showPhase()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Part of it may be done.
            if let report = try? await engine.unhandledChanges() { try? await take(report) }
            syncFailure = Self.sentence(error)
            status.question = Self.question(error)
            if case SyncError.removed = error { status.notices = [.removed] }
            await showPhase()
            throw LibraryError.failed(Self.sentence(error))
        }
    }

    /// Without pushes, sync only comes later. So a failure is no news.
    private func subscribe() async {
        guard !isSubscribed, let store = configuration.store as? any CloudStore else { return }
        isSubscribed = (try? await store.subscribe()) != nil
    }

    func showPhase() async {
        status.phase = (syncFailure ?? transferFailures.first).map { .failed($0) } ?? .idle
        await publish()
    }

    public func startAgain() async throws {
        guard let store = configuration.store as? any CloudStore else { return }
        do { try await store.startAgain() } catch { throw LibraryError.failed(Self.sentence(error)) }
        isSubscribed = false
        try await sync()
    }

    private static func question(_ error: any Error) -> SyncStatus.Question? {
        switch error {
        case is CloudDataCleared: .dataDeleted
        case is CloudAccountChanged: .otherAccount
        default: nil
        }
    }

    private func take(_ report: SyncReport) async throws {
        quiet = report.quietDevices
        guard !report.changed.isEmpty else { return }
        try await refresh(report.changed)
        try await handled(report)
    }

    /// Erases photos that were in Recently Deleted for 30 days.
    private func eraseOld() async throws {
        let limit = configuration.now().addingTimeInterval(-30 * 86400)
        let old = catalog.photos.values.filter { $0.photo.trashed.map { $0 < limit } ?? false }.compactMap { DocumentID($0.photo.id) }
        guard !old.isEmpty else { return }
        try await erase(old)
    }

    /// Deletes photos for good, with what their faces look like.
    func erase(_ photos: [DocumentID]) async throws {
        let all = photos + prints(of: photos.map(\.description))
        try await engine.edit([], deleting: all)
        try await refresh(all)
    }

    // MARK: Devices

    public func pairingCode() async throws -> GalleryModel.PairingCode {
        if let offer { try? await engine.cancelOffer(offer.code) }
        let code = SyncKit.PairingCode(app: Layout.app.id), now = configuration.now()
        offer = (code, now)
        requests = [:]
        return GalleryModel.PairingCode(text: code.text, expires: now.addingTimeInterval(SyncKit.PairingCode.lifetime))
    }

    public func joinRequest() async throws -> GalleryModel.JoinRequest {
        while let offer {
            do {
                if let request = try await engine.joinRequest(for: offer.code, offeredAt: offer.at) {
                    let id = UUID().uuidString
                    requests[id] = request
                    return GalleryModel.JoinRequest(id: id, device: request.name, deviceKind: Self.kind(request.kind), number: request.confirmation)
                }
            } catch SyncError.codeExpired { throw LibraryError.expired } catch is CancellationError { throw CancellationError() } catch {
                throw LibraryError.failed(Self.sentence(error))
            }
            try await Task.sleep(for: configuration.pollInterval)
        }
        throw LibraryError.expired
    }

    public func approve(_ request: GalleryModel.JoinRequest) async throws {
        guard let known = requests[request.id], let offer else { throw LibraryError.expired }
        do { try await engine.approve(known, for: offer.code, offeredAt: offer.at) } catch SyncError.codeExpired { throw LibraryError.expired } catch {
            throw LibraryError.failed(Self.sentence(error))
        }
        requests = [:]
        self.offer = nil
        await publish()
        wake()
    }

    public func decline(_ request: GalleryModel.JoinRequest) async {
        if let offer { try? await engine.cancelOffer(offer.code) }
        offer = nil
        requests = [:]
    }

    public func removeDevice(_ id: String) async throws {
        do {
            let report = try await engine.remove(id)
            try await take(report)
            await note(report)
        } catch { throw LibraryError.failed(Self.sentence(error)) }
        await publish()
        wake()
    }
}

/// Hands each new state to everyone who listens, and the last one to those
/// who come later.
final class Broadcast: @unchecked Sendable {
    private let lock = NSLock()
    private var last: LibraryState?
    private var listeners: [UUID: AsyncStream<LibraryState>.Continuation] = [:]

    func send(_ state: LibraryState) {
        lock.withLock {
            guard state != last else { return }
            last = state
            for listener in listeners.values { listener.yield(state) }
        }
    }

    func stream() -> AsyncStream<LibraryState> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in self?.remove(id) }
            lock.withLock {
                listeners[id] = continuation
                if let last { continuation.yield(last) }
            }
        }
    }

    private func remove(_ id: UUID) { lock.withLock { listeners[id] = nil } }

    var current: LibraryState? { lock.withLock { last } }
}
