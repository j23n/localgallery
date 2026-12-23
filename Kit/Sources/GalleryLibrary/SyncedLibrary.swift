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
    let uploads = Repeating(), downloads = Repeating()
    /// How many syncs have ended, whether they worked or not.
    private var syncs = 0
    /// What there was to upload when the upload began.
    var uploadTotal: Int64 = 0
    /// The code that this device shows, and when it began to.
    var offer: (code: SyncKit.PairingCode, at: Date)?
    var requests: [String: SyncKit.JoinRequest] = [:]

    init(engine: SyncEngine, configuration: LibraryConfiguration) async throws {
        self.engine = engine
        self.configuration = configuration
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("LocalGallery-" + UUID().uuidString)
        try await load()
    }

    // MARK: State

    public nonisolated func updates() -> AsyncStream<LibraryState> { broadcast.stream() }

    /// Reads every document. What other devices changed before is in there.
    private func load() async throws {
        let report = try await engine.unhandledChanges()
        for id in try await engine.entities() { try await read(id) }
        if !report.changed.isEmpty { try await engine.handled(report) }
        await publish()
    }

    private func read(_ id: DocumentID) async throws {
        let key = id.description
        switch id.kind {
        case Layout.photo:
            var entry = try await engine.read(id) { PhotoEntry(id, $0) } ?? nil
            if entry?.mayHaveBeenErased == true, let erasure = try await engine.revival(of: id) { entry?.noteErasure(erasure) }
            catalog.photos[key] = entry
        case Layout.album: catalog.albums[key] = try await engine.read(id) { AlbumEntry(id, $0) } ?? nil
        case Layout.person: catalog.people[key] = try await engine.read(id) { PersonEntry(id, $0) } ?? nil
        case Layout.library where id == Layout.main: catalog.library = try await engine.read(id) { LibraryEntry($0) } ?? LibraryEntry()
        default: break
        }
        if let entry = catalog.photos[key] { catalog.photos[key]?.photo.onDevice = onDevice(entry) }
    }

    func onDevice(_ entry: PhotoEntry) -> PictureSizes {
        func has(_ reference: BlobReference?) -> Bool { reference.map(engine.isOnDevice) ?? false }
        var result: PictureSizes = []
        if has(entry.reference(.thumb, entry.photo.shownEdit)) { result.insert(.thumb) }
        if has(entry.reference(.preview, entry.photo.shownEdit)) { result.insert(.preview) }
        if has(entry.blobs["original"]) { result.insert(.original) }
        return result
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
            devices.append(Device(id: device.id, name: device.name, kind: Self.kind(device.kind), isThisDevice: device.isThisDevice,
                                  lastSeen: device.lastSynced, isQuiet: quiet.contains(device.id)))
        }
        await learnNames()
        var state = catalog.state(author: author)
        state.devices = devices
        status.libraryBytes = catalog.photos.values.reduce(0) { $0 + $1.photo.originalBytes }
        status.localBytes = catalog.photos.values.reduce(0) { sum, entry in
            sum + entry.blobs.values.filter(engine.isOnDevice).reduce(0) { $0 + Int64($1.size) }
        }
        state.sync = status
        broadcast.send(state)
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
        for entry in catalog.people.values { entry.contest?.writers.values.forEach(note) }
        for id in unknown { if let writer = await engine.writer(id) { names[id] = (writer.name, Self.kind(writer.kind)) } }
    }

    private func author(_ writer: Writer) -> Author {
        let known = writer.device.flatMap { names[$0] }
        return Author(device: known?.name ?? "Another device", deviceKind: known?.kind ?? .mac, date: writer.date)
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
        guard !engine.isOnDevice(reference) else { return }
        do { try await engine.download(reference) } catch is CancellationError { throw CancellationError() } catch { throw LibraryError.notReachable }
        if let entry = catalog.photos[photo] { catalog.photos[photo]?.photo.onDevice = onDevice(entry) }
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
        let url = folder.appendingPathComponent(entry.photo.name.replacingOccurrences(of: "/", with: "-"))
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
        loop?.cancel()
        sleeper?.cancel()
        await loop?.value
        loop = nil
        await uploads.stop()
        await downloads.stop()
        try? FileManager.default.removeItem(at: temporary)
        await engine.close()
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
            await subscribe()
            syncFailure = Self.trouble(report)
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
        try await engine.handled(report)
    }

    /// Erases photos that were in Recently Deleted for 30 days.
    private func eraseOld() async throws {
        let limit = configuration.now().addingTimeInterval(-30 * 86400)
        let old = catalog.photos.values.filter { $0.photo.trashed.map { $0 < limit } ?? false }.compactMap { DocumentID($0.photo.id) }
        guard !old.isEmpty else { return }
        try await engine.edit([], deleting: old)
        try await refresh(old)
    }

    /// What the person has to know after a sync that worked.
    private static func trouble(_ report: SyncReport) -> String? {
        if report.needsNewerApp { return "Another device uses a newer version of LocalGallery. Update this one." }
        if report.isLeftOut { return "This device isn’t in the library’s list of devices. Add it again from another one." }
        if !report.heldFor.isEmpty { return "A device that was removed is back in the list. Remove it, or this device stops sending changes." }
        if report.isKeyringDisputed { return "Two devices removed each other. Remove the one you lost." }
        return nil
    }

    static func sentence(_ error: any Error) -> String {
        switch error {
        case SyncError.removed: "This device was removed from the library on another device."
        case SyncError.alreadySetUp: "There’s already a library here. Join it from this device instead."
        case SyncError.needsNewerApp: "Another device uses a newer version of LocalGallery. Update this one."
        case SyncError.contentLost: "The content of a photo on this device is damaged."
        case SyncError.inUse: "LocalGallery already has this library open."
        case SyncError.unreadableCopy: "The library on this device can’t be opened, because its key is missing."
        case is CloudDataCleared: "LocalGallery’s data was deleted in iCloud. Your photos are still on this device."
        case is CloudAccountChanged: "Another iCloud account is signed in on this device. Your library isn’t synced with it."
        case ObjectStoreError.unavailable(TestStore.offline): "Offline"
        case ObjectStoreError.unavailable(let reason): "The other devices can’t be reached: \(reason)"
        case let error as LibraryError: error.errorDescription ?? "Something went wrong."
        default: "Something went wrong: \(error)"
        }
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
        do { try await take(engine.remove(id)) } catch { throw LibraryError.failed(Self.sentence(error)) }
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
