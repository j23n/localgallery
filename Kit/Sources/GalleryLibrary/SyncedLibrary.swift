import Automerge
import Crypto
import Foundation
import GalleryModel
import SyncKit
import SyncKitUI

/// The library on SyncKit. Its documents are the truth; the state for the
/// screens is worked out from them and kept in memory.
public actor SyncedLibrary: Library {
    public nonisolated let engine: SyncEngine
    let configuration: LibraryConfiguration
    var catalog = Catalog()
    var status = SyncStatus()
    /// Names of the devices that made changes, by ID.
    private var names: [String: (name: String, kind: Device.Kind)] = [:]

    nonisolated let broadcast = Broadcast()
    /// Says that something changed here, so that it's time to sync.
    public nonisolated let edits: AsyncStream<Void>
    private nonisolated let edited: AsyncStream<Void>.Continuation
    private nonisolated let temporary: URL
    public nonisolated let shelf: (any PictureShelf)?

    private var loop: Task<Void, Never>?
    private var sleeper: Task<Void, any Error>?
    /// Set when something changed since the loop last looked.
    private var isAwake = false
    /// What went wrong last, with the sync and with the files.
    private var syncFailure: String?
    var transferFailures = TransferFailures()
    private var isSubscribed = false
    let uploads = Repeating(), downloads = Repeating(), looking = Repeating(), sorting = Repeating(), grouping = Repeating(), arriving = Repeating()
    /// What it looks for on photos that were here before. Nil while it doesn't.
    var searching: (tags: Bool, faces: Bool)?
    /// Why it doesn't look at those that are ready.
    var lookPause: LookPause?
    /// How many imports run now.
    var imports = 0
    /// When something that goes on for a while last showed how far it is, and
    /// how long it waits before it does again.
    private var published = ContinuousClock.now, publishPause = Duration.seconds(2)
    /// The person wants it to go on although the device should rest.
    var looksAnyway = false
    /// Photos that a look failed on, until the app starts again.
    var unreadable: Set<String> = []
    let sorter = FaceSorting()
    /// Whether something about faces changed since they were sorted.
    var isUnsorted = false
    let similar = SimilarSearch()
    /// Whether something about photos changed since they were grouped.
    var isUngrouped = false
    /// The last import from another app, until it has ended.
    var lastImport: Task<Void, Never>?
    /// How many times it reads every document now, and what changed meanwhile.
    private var loads = 0, touched: Set<DocumentID> = []
    /// How many syncs have ended, whether they worked or not.
    private var syncs = 0
    /// What there was to upload when the upload began.
    var uploadTotal: Int64 = 0
    /// Files that haven't all gone up. Nil until the first look.
    var waiting: Set<BlobReference>?
    /// When a file was last read, so that nothing deletes it meanwhile.
    var readAt: [BlobReference: Date] = [:]
    /// How many pictures are here while others are missing. Nil when there's
    /// nothing much.
    var fetching: SyncProgress?
    /// Whether every file has to stay here, because the library that has the
    /// others is about to be left.
    var holdsEverything = false
    var notes: DeviceNotes

    init(engine: SyncEngine, configuration: LibraryConfiguration) async throws {
        self.engine = engine
        self.configuration = configuration
        notes = DeviceNotes(of: configuration.folder)
        shelf = try? SealedShelf(of: configuration.folder, secrets: configuration.secrets)
        (edits, edited) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("LocalGallery-" + UUID().uuidString)
        status.lastSync = await engine.lastSynced
        status.phase = await engine.phase == .off ? .off : .idle
        try await load()
    }

    // MARK: The first launch

    /// Whether the first launch comes first: there's nothing here, and the
    /// person hasn't begun.
    public func isNew() async -> Bool {
        let isEmpty = catalog.photos.isEmpty && catalog.albums.isEmpty && catalog.people.isEmpty
        return await engine.phase == .off && isEmpty && notes.hasBegun != true
    }

    /// The person is done with the first launch.
    public func begin() {
        notes.hasBegun = true
        notes.save()
    }

    // MARK: State

    public nonisolated func updates() -> AsyncStream<LibraryState> { broadcast.stream() }

    /// Reads every document. What other devices changed before is in there, and
    /// what isn't here anymore goes.
    func load() async throws {
        loads += 1
        defer {
            loads -= 1
            if loads == 0 { touched = [] }
        }
        let report = try await engine.unhandledChanges()
        // In the order of the database, which has to decrypt much more otherwise.
        let here = try await engine.entities(), kept = Set(here)
        let gone = (Array(catalog.photos.keys) + catalog.albums.keys + catalog.people.keys + catalog.prints.keys).compactMap { DocumentID($0) }.filter { !kept.contains($0) }
        // Clues are read when it's time to look for similar photos.
        try await readAll(here.filter { $0.kind != Layout.clues } + gone + [Layout.main].compactMap(\.self))
        isUngrouped = true
        while let id = touched.popFirst() { try await readOnce(id) }
        try await handled(report)
        await publish()
    }

    private func readAll(_ ids: [DocumentID]) async throws {
        let readings = try await engine.readAll(ids) { [engine] id, document in
            var reading = Reading(id, document)
            reading.lookForFiles(engine)
            return reading
        }
        for (id, reading) in zip(ids, readings) {
            var reading = reading ?? Reading(id, nil)
            try await reading.lookForDeletion(of: id, engine)
            note(reading, of: id)
        }
    }

    /// Everything but the new recovery code, which the person hears of first.
    private func handled(_ report: SyncReport) async throws {
        guard !report.changed.isEmpty else { return }
        var report = report
        report.recoveryCodeChanged = false
        try await engine.handled(report)
    }

    private func read(_ id: DocumentID) async throws {
        try await readOnce(id)
        if loads > 0 { touched.insert(id) }
    }

    private func readOnce(_ id: DocumentID) async throws {
        var reading = Reading(id, nil)
        if id.kind != Layout.clues { reading = try await engine.read(id) { Reading(id, $0) } ?? reading }
        try await reading.lookForDeletion(of: id, engine)
        // Here, so that no file can come or go before it's noted.
        reading.lookForFiles(engine)
        note(reading, of: id)
    }

    private func note(_ reading: Reading, of id: DocumentID) {
        let key = id.description
        switch reading {
        case .photo(let entry):
            let old = catalog.photos[key]
            if entry?.people != old?.people || (entry?.photo.trashed == nil) != (old?.photo.trashed == nil) { isUnsorted = true }
            if entry.flatMap(SimilarFinder.Shot.init) != old.flatMap(SimilarFinder.Shot.init) { isUngrouped = true }
            catalog.photos[key] = entry
            // A file that is new and already here was made here, so it has to go up.
            guard waiting != nil, let entry else { return }
            for name in entry.here { if let blob = entry.blobs[name], old?.blobs.values.contains(blob) != true { waiting?.insert(blob) } }
        case .clues: isUngrouped = true
        case .album(let entry): catalog.albums[key] = entry
        case .prints(let prints):
            catalog.prints[key] = prints
            isUnsorted = true
        case .person(let entry):
            catalog.people[key] = entry
            isUnsorted = true
        case .library(let entry):
            catalog.library = entry
            isUnsorted = true
        case .other: break
        }
    }

    /// Notes which files of a photo are on this device. To ask the disk about
    /// every photo after every change would take seconds in a large library.
    func lookForFiles(of photo: String) {
        catalog.photos[photo]?.lookForFiles(engine)
        if loads > 0, let id = DocumentID(photo) { touched.insert(id) }
    }

    func readAgain(_ id: DocumentID) async throws { try await read(id) }

    /// Reads documents again and tells the screens.
    func refresh(_ ids: some Sequence<DocumentID>) async throws {
        for id in ids { try await read(id) }
        await publish()
    }

    func publish() async {
        await learnNames()
        var state = catalog.state(author: author)
        status.libraryBytes = catalog.photos.values.reduce(0) { $0 + $1.photo.originalBytes }
        measure()
        state.sync = status
        let looks = looks()
        state.tagging = Tagging(isOn: catalog.library.findsTags, look: looks.tags)
        state.faceFinding = FaceFinding(isOn: catalog.library.faceRound.map { !$0.isEmpty }, isPossible: configuration.faceFinder != nil, look: looks.faces)
        broadcast.send(state)
        startSorting()
        startGrouping()
    }

    /// Shows what's new, seldom enough that a large library has time for more
    /// than that.
    /// - Returns: whether it did.
    @discardableResult
    func publishSometimes() async -> Bool {
        let start = ContinuousClock.now
        guard start - published > publishPause else { return false }
        published = start
        await publish()
        published = .now
        publishPause = max(.seconds(2), (published - start) * 10)
        return true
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
            do {
                if try await download(reference, of: photo) { publishSoon() }
                return
            } catch LibraryError.notReachable {
                guard loop != nil, configuration.hasStore, await engine.phase != .off else { throw LibraryError.notReachable }
            }
            // Every sync looks for what's missing.
            while syncs == before, !engine.isOnDevice(reference) { try await Task.sleep(for: .milliseconds(200)) }
            _ = try entry(photo)
        }
    }

    func fetch(_ reference: BlobReference, of photo: String) async throws {
        if try await download(reference, of: photo) { await publish() }
    }

    /// Tells the screens which pictures have arrived, once for all of a page.
    /// The next picture has to wait while the state is worked out, and in a
    /// large library that takes longer than to fetch it.
    private func publishSoon() {
        arriving.start { [weak self] _ in
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            await self?.publish()
        }
    }

    /// Whether it wasn't on this device before.
    private func download(_ reference: BlobReference, of photo: String) async throws -> Bool {
        readAt[reference] = configuration.now()
        guard !engine.isOnDevice(reference) else { return false }
        do { try await engine.download(reference) } catch is CancellationError { throw CancellationError() } catch { throw LibraryError.notReachable }
        lookForFiles(of: photo)
        return true
    }

    public func original(of photo: String) async throws -> URL {
        let entry = try entry(photo)
        let render = entry.photo.shown.flatMap { $0.steps == nil ? entry.blobs["render." + $0.id] : nil }
        guard let reference = render ?? entry.blobs["original"] else { throw LibraryError.notFound }
        let type = render == nil ? nil : entry.photo.shownEdit.flatMap { entry.finished[$0] }
        return try await copy(reference, of: entry.photo, type: type)
    }

    public func liveVideo(of photo: String) async throws -> URL {
        let entry = try entry(photo)
        guard entry.photo.playsLive, let reference = entry.blobs["live" + (entry.photo.shownEdit.map { "." + $0 } ?? "")]
        else { throw LibraryError.notFound }
        return try await copy(reference, of: entry.photo, type: "mov")
    }

    /// A readable copy of one of a photo's files, under the photo's name.
    /// - Parameter type: The file's extension, or nil for that of the original.
    private func copy(_ reference: BlobReference, of photo: Photo, type: String?) async throws -> URL {
        try await fetch(reference, of: photo.id)
        // A folder of its own, so that the file keeps its name.
        let folder = temporary.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = photo.name.replacingOccurrences(of: "/", with: "-")
        if let type { name = (name as NSString).deletingPathExtension + "." + type }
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

    /// Looks after the library until ``close()``: erases what was deleted long
    /// ago, and finds what's on photos. Whoever has the library syncs it
    /// (``LibrarySync``).
    func startLoop() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.lookAfter()
                if let nap = await self?.nap(.seconds(60)) { try? await nap.value } else if self == nil { return }
            }
        }
    }

    private func lookAfter() async {
        isAwake = false
        // It can't change anything until it has read the library it joined.
        guard await engine.phase != .catchingUp else { return }
        try? await tidy()
        startLooking()
    }

    /// Erases what nobody needs anymore.
    private func tidy() async throws {
        guard await engine.phase != .catchingUp else { return }
        try await eraseOld()
        try await dropOldPrints()
    }

    /// Nil when there's no time to sleep: something changed meanwhile, or the
    /// library closes.
    private func nap(_ interval: Duration) -> Task<Void, any Error>? {
        guard !isAwake, !Task.isCancelled else { return nil }
        let nap = Task { try await Task.sleep(for: interval) }
        sleeper = nap
        return nap
    }

    /// Has the loop look now, and says that it's time to sync, after a change
    /// here.
    func wake() {
        isAwake = true
        sleeper?.cancel()
        edited.yield()
    }

    /// Stops everything and lets go of the folder.
    public func close() async {
        await stop()
        await engine.close()
    }

    private func stop() async {
        loop?.cancel()
        sleeper?.cancel()
        await loop?.value
        loop = nil
        await uploads.stop()
        await downloads.stop()
        await looking.stop()
        await sorting.stop()
        await grouping.stop()
        await arriving.stop()
        edited.finish()
        try? FileManager.default.removeItem(at: temporary)
    }

    /// Sends and reads changes. Files go apart from this, because they can take
    /// hours.
    @discardableResult
    func syncDocuments() async throws -> SyncReport {
        defer { syncs += 1 }
        do {
            if status.phase == .off { status.phase = .syncing }
            let report = try await engine.sync()
            try await apply(report)
            try await tidy()
            await subscribe()
            syncFailure = nil
            status.lastSync = await engine.lastSynced
            await noteUploads()
            await showPhase()
            return report
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Part of it may be done.
            if let report = try? await engine.unhandledChanges() { try? await apply(report) }
            syncFailure = Self.sentence(error)
            await showPhase()
            throw error
        }
    }

    public func transfer() async throws {
        do { try await transferFiles() } catch is CancellationError { throw CancellationError() } catch { throw LibraryError.failed(Self.sentence(error)) }
    }

    /// Waits until the files have gone up and come down.
    func transferFiles() async throws {
        guard await engine.phase == .on else { return }
        startTransfers()
        for transfers in [uploads, downloads] { await transfers.finish() }
        if let failure = transferFailures.first { throw failure }
    }

    /// Without pushes, sync only comes later. So a failure is no news. Only
    /// iCloud sends any.
    private func subscribe() async {
        guard !isSubscribed, let cloud = configuration.cloud, configuration.places?.isCloud ?? true else { return }
        isSubscribed = (try? await cloud.subscribe()) != nil
    }

    func showPhase() async {
        let failure = syncFailure ?? transferFailures.first.map(Self.sentence)
        status.phase = await engine.phase == .off ? .off : failure.map { .failed($0) } ?? .idle
        await publish()
    }

    /// Forgets what is only about sync, after the person turned it off.
    func leaveSync() async {
        letGo()
        (syncFailure, transferFailures) = (nil, TransferFailures())
        await noteUploads()
        await showPhase()
    }

    /// Goes on after `CloudDataCleared` or `CloudAccountChanged`.
    func startAgain() async throws {
        if let places = configuration.places, places.serviceKind != nil { return try await places.startAgain() }
        guard let cloud = configuration.cloud else { return }
        try await cloud.startAgain()
        // Pushes belong to the data that was deleted, or to the old account.
        isSubscribed = false
        await subscribe()
    }

    /// Reads again what a report says changed, and notes that it did.
    func apply(_ report: SyncReport) async throws {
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

    /// Deletes photos for good, with what the app saw on them.
    func erase(_ photos: [DocumentID]) async throws {
        let names = photos.map(\.description), all = photos + prints(of: names) + clues(of: names)
        try await engine.edit([], deleting: all)
        try await refresh(all)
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
