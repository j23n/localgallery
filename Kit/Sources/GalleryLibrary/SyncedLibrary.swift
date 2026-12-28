import Automerge
import Crypto
import Foundation
import GalleryModel
import SyncKit
import SyncKitUI

/// The library on SyncKit. Its documents are the truth. The state for the
/// screens is worked out from them, with the help of the ``Catalog``.
public actor SyncedLibrary: Library {
    public nonisolated let engine: SyncEngine
    let configuration: LibraryConfiguration
    let catalog: Catalog
    var status = SyncStatus()
    /// Names of the devices that made changes, by ID.
    private var names: Catalog.Names = [:]

    nonisolated let broadcast = Broadcast()
    /// Says that something changed here, so that it's time to sync.
    public nonisolated let edits: AsyncStream<Void>
    private nonisolated let edited: AsyncStream<Void>.Continuation
    private nonisolated let temporary: URL
    public nonisolated let shelf: (any PictureShelf)?
    /// For the index and the kept state. Nil when the keys can't be read, and
    /// then neither is kept.
    let catalogKey: SymmetricKey?

    private var loop: Task<Void, Never>?
    private var sleeper: Task<Void, any Error>?
    /// Set when something changed since the loop last looked.
    private var isAwake = false
    /// What went wrong last, with the sync and with the files.
    private var syncFailure: String?
    var transferFailures = TransferFailures()
    private var isSubscribed = false
    /// What this device is connected to. Nil until the system said so.
    var connection: Connection?
    private var watching: Task<Void, Never>?
    /// The upload that runs now.
    var sending: Task<Void, any Error>?
    let uploads = Repeating(), downloads = Repeating(), looking = Repeating(), sorting = Repeating(), grouping = Repeating(), arriving = Repeating(), keeping = Repeating(), keepingState = Repeating()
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
    /// Whether something about faces changed since they were sorted, and
    /// whether they're being sorted.
    var isUnsorted = false, isSortingFaces = false
    let similar = SimilarSearch()
    /// Whether something about photos changed since they were grouped, whether
    /// they're being grouped, and whether all clues were there for it.
    var isUngrouped = false, isGrouping = false, hasAllClues = false
    /// The last import from another app, until it has ended.
    var lastImport: Task<Void, Never>?
    /// What changed since each of those began that read many documents now.
    private var changedMeanwhile: [UUID: Set<DocumentID>] = [:]
    /// The catalog has everything up to here.
    var upToDate: Bookmark?
    /// How many documents were read since ``upToDate``, and when that was. Nil
    /// until everything was read once.
    var unkept = 0, keptAt: ContinuousClock.Instant?
    /// Which of the states that the screens got was written down last, and when.
    /// Nil while there's no file.
    private var keptState = 0, stateKeptAt: ContinuousClock.Instant?
    /// What the index, with which it opened, still needs.
    private var check = Check.none
    private var checking: Task<Void, Never>?
    private enum Check {
        case none
        /// Files may have come or gone since.
        case files
        /// Another version of the app wrote it.
        case everything
    }
    /// When the index failed last.
    private var failedAt: ContinuousClock.Instant?
    /// Reads everything into a new index.
    private var replacing: Task<Void, Never>?
    /// Whether the new index still lacks documents. Until it has them, the
    /// screens keep what they show.
    private var isIncomplete = false
    /// How many syncs have ended, whether they worked or not.
    private var syncs = 0
    /// What there was to upload when the upload began.
    var uploadTotal: Int64 = 0
    /// Files that haven't all gone up. Nil until the first look.
    var waiting: Set<UInt64>?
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
        let shelf = try? SealedShelf(of: configuration.folder, secrets: configuration.secrets)
        self.shelf = shelf
        catalogKey = shelf?.key
        catalog = try Catalog(CatalogIndex.open(for: configuration.folder, key: shelf?.key))
        // From versions that kept everything in one file.
        try? FileManager.default.removeItem(at: configuration.folder.deletingLastPathComponent().appendingPathComponent(configuration.folder.lastPathComponent + ".catalog"))
        (edits, edited) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        temporary = ReadableCopies.newFolder()
        status.lastSync = await engine.lastSynced
        status.phase = await engine.phase == .off ? .off : .idle
        stateKeptAt = FileManager.default.fileExists(atPath: KeptState.file(of: configuration.folder).path) ? .now : nil
        if try await !openIndex() { try await load() }
    }

    // MARK: The first launch

    /// Whether the first launch comes first: there's nothing here, and the
    /// person hasn't begun.
    public func isNew() async -> Bool {
        let isEmpty = catalog.count == 0
        return await engine.phase == .off && isEmpty && notes.hasBegun != true
    }

    /// The person is done with the first launch.
    public func begin() {
        notes.hasBegun = true
        notes.save()
    }

    // MARK: State

    public nonisolated func updates() -> AsyncStream<LibraryState> { broadcast.stream() }

    /// Starts from the index, with what changed since.
    /// - Returns: false when that can't be. Then every document is read.
    private func openIndex() async throws -> Bool {
        guard let progress = catalog.index.part(.progress, as: CatalogIndex.Progress.self), let bookmark = progress.bookmark,
              let changed = try await engine.touched(since: bookmark) else { return false }
        (upToDate, keptAt) = (bookmark, .now)
        // Another version may also sort in another way.
        let isCurrent = progress.version == configuration.version
        (isUnsorted, isUngrouped, hasAllClues) = (!progress.isSorted || !isCurrent, !progress.isGrouped || !isCurrent, progress.isGrouped)
        check = isCurrent ? .files : .everything
        if !isUngrouped {
            let shots = shots(), groups = catalog.similar
            Task { [similar] in await similar.remember(shots, groups) }
        }
        let report = try await engine.unhandledChanges()
        try await readAll(Array(changed.union(report.changed)))
        try await handled(report)
        await publish()
        return true
    }

    /// Reads every document. What other devices changed before is in there, and
    /// what isn't here anymore goes.
    func load() async throws {
        let index = catalog.index
        let bookmark = try await engine.bookmark(), report = try await engine.unhandledChanges()
        // In the order of the database, which has to decrypt much more otherwise.
        let here = try await engine.entities(), kept = Set(here)
        let known = Array(catalog.notes.keys) + catalog.albums.keys + catalog.people.keys + catalog.index.allPrints().map(\.id)
        let gone = known.compactMap { DocumentID($0) }.filter { !kept.contains($0) }
        try await readAll(here + gone + [Layout.main].compactMap(\.self))
        // It failed meanwhile, and the new one is read into apart from this.
        guard index === catalog.index else { return }
        // An earlier one is as good, and nothing since then was forgotten.
        (upToDate, keptAt) = (upToDate ?? bookmark, keptAt ?? .now)
        isIncomplete = false
        try await handled(report)
        await publish()
    }

    /// Reads many documents, several at the same time.
    private func readAll(_ ids: [DocumentID]) async throws {
        let load = UUID()
        changedMeanwhile[load] = []
        defer { changedMeanwhile[load] = nil }
        // Clues are read when it's time to look for similar photos.
        let read = ids.filter { $0.kind != Layout.clues }
        if read.count < ids.count { isUngrouped = true }
        let readings = try await engine.readAll(read) { [engine] id, document in
            var reading = Reading(id, document)
            reading.lookForFiles(engine)
            reading.code()
            return reading
        }
        for (id, reading) in zip(read, readings) {
            var reading = reading ?? Reading(id, nil)
            try await reading.lookForDeletion(of: id, engine)
            try note(reading, of: id)
        }
        // Each load has a set of its own, so none waits for what another one reads.
        while let id = changedMeanwhile[load]?.popFirst() { try await readOnce(id) }
    }

    // MARK: Writing it down

    /// Looks beside everything else at what the index can't know.
    private func checkKept() {
        guard check != .none else { return }
        // Slowly, because the person has just opened the app.
        checking = Task(priority: .utility) { [weak self] in await self?.checkNow() }
    }

    private func checkNow() async {
        switch check {
        case .none: return
        // After an update of the app, this may show something new.
        case .everything: do { try await load() } catch { return }
        case .files:
            let photos = catalog.photos.map(\.id), size = 500
            for start in stride(from: 0, to: photos.count, by: size) {
                let entries = catalog.index.entries(photos[start..<min(start + size, photos.count)])
                await Self.withOtherFiles(entries, engine).forEach(lookForFiles)
                guard !Task.isCancelled else { return }
            }
            await publish()
        }
        let isNewVersion = check == .everything
        check = .none
        // Right away, or the next start reads everything once more.
        if isNewVersion { startKeeping() }
    }

    /// The photos with other files on this device than their entries say.
    @concurrent
    private static func withOtherFiles(_ entries: [PhotoEntry], _ engine: SyncEngine) async -> [String] {
        entries.filter { entry in
            var now = entry
            now.lookForFiles(engine)
            return now.here != entry.here
        }.map(\.photo.id)
    }

    /// Notes how far the index is, when the next start would have much to read
    /// again without that. The index itself is always written along.
    /// - Parameter isLeaving: whether the app may stop soon.
    func keepSometimes(isLeaving: Bool = false) {
        guard unkept >= 100 || isLeaving && unkept > 0 else { return }
        if let keptAt, !isLeaving, unkept < 5000, keptAt.duration(to: .now) < .seconds(300) { return }
        startKeeping()
    }

    /// The person left the app. Returns once what's worth it is written down.
    public func leave() async {
        keepState(isLeaving: true)
        keepSometimes(isLeaving: true)
        await keepingState.finish()
        await keeping.finish()
    }

    /// Writes down what the screens show. That's quick, but not after every
    /// change. The person sees nothing older than from when they left the app,
    /// unless it crashed.
    func keepState(isLeaving: Bool = false) {
        if let stateKeptAt, !isLeaving, stateKeptAt.duration(to: .now) < .seconds(300) { return }
        guard broadcast.count != keptState || stateKeptAt == nil else { return }
        keepingState.start { [weak self] _ in await self?.writeState() }
    }

    private func writeState() async {
        guard let key = catalogKey, let state = broadcast.current else { return }
        (keptState, stateKeptAt) = (broadcast.count, .now)
        // Without it, the next start takes longer, and that's all.
        try? await KeptState.write(state.atRest, to: KeptState.file(of: configuration.folder), key: key)
    }

    func keep() async {
        startKeeping()
        await keeping.finish()
    }

    private func startKeeping() { keeping.start { [weak self] _ in await self?.write() } }

    private func write() async {
        guard let upToDate else { return }
        do {
            // A change may be in the documents and not in the catalog yet. So
            // what changed before the bookmark is read once more.
            let bookmark = try await engine.bookmark()
            guard let changed = try await engine.touched(since: upToDate) else { return }
            try await readAll(Array(changed))
            self.upToDate = bookmark
            (unkept, keptAt) = (0, .now)
            await publish()
            guard !catalog.index.hasFailed else { return }
            try await engine.forgetTouched(before: bookmark)
        } catch {
            // The next start takes longer, and that's all.
        }
    }

    /// How far the index is, for the next start.
    private var progress: CatalogIndex.Progress {
        CatalogIndex.Progress(bookmark: upToDate, version: check == .everything ? "" : configuration.version, isSorted: !isUnsorted && !isSortingFaces,
                              isGrouped: !isUngrouped && !isGrouping && hasAllClues)
    }

    /// Reads everything into a new index, after the last one failed.
    private func replaceIndex() {
        guard replacing == nil else { return }
        // When it fails right away again, there may be no room for one.
        let isAgain = failedAt.map { $0.duration(to: .now) < .seconds(600) } ?? false
        failedAt = .now
        catalog.index.close()
        guard let index = try? CatalogIndex.replace(for: configuration.folder, key: isAgain ? nil : catalogKey) else { return }
        catalog.startOver(index)
        (upToDate, isUnsorted, isUngrouped, isIncomplete) = (nil, true, true, true)
        readIntoIndex()
    }

    private func readIntoIndex() {
        replacing = Task { [weak self] in
            try? await self?.load()
            await self?.hasReplacedIndex()
        }
    }

    private func hasReplacedIndex() { replacing = nil }

    /// Waits for a new index if the last one failed.
    /// - Returns: whether it did.
    func recoverIndex() async -> Bool {
        if catalog.index.hasFailed { replaceIndex() } else if isIncomplete, replacing == nil { readIntoIndex() }
        guard let replacing else { return false }
        await replacing.value
        return true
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
        noteChange(of: id)
    }

    private func noteChange(of id: DocumentID) { for load in changedMeanwhile.keys { changedMeanwhile[load]?.insert(id) } }

    private func readOnce(_ id: DocumentID) async throws {
        var reading = Reading(id, nil)
        if id.kind != Layout.clues { reading = try await engine.read(id) { Reading(id, $0) } ?? reading }
        try await reading.lookForDeletion(of: id, engine)
        // Here, so that no file can come or go before it's noted.
        reading.lookForFiles(engine)
        try note(reading, of: id)
    }

    private func note(_ reading: Reading, of id: DocumentID) throws {
        let key = id.description
        unkept += 1
        switch reading {
        case .photo(let entry, let coded):
            let (old, isNew) = try catalog.note(entry, of: key, coded: coded)
            guard isNew else { return }
            if entry?.people != old?.people || (entry?.photo.trashed == nil) != (old?.photo.trashed == nil) { isUnsorted = true }
            if entry.flatMap(SimilarFinder.Shot.init) != old.flatMap(SimilarFinder.Shot.init) { isUngrouped = true }
            // A file that is new and already here was made here, so it has to go up.
            guard waiting != nil, let entry else { return }
            for name in entry.here { if let blob = entry.blobs[name], old?.blobs.values.contains(blob) != true { waiting?.insert(blob.key) } }
        case .clues: isUngrouped = true
        case .album(let entry): catalog.note(entry, of: key)
        case .prints(let prints): if catalog.note(prints, of: key) { isUnsorted = true }
        case .person(let entry): if catalog.note(entry, of: key) { isUnsorted = true }
        case .library(let entry): if catalog.note(entry) { isUnsorted = true }
        case .other: break
        }
    }

    /// Notes which files of a photo are on this device. To ask the disk about
    /// every photo after every change would take seconds in a large library.
    func lookForFiles(of photo: String) {
        if var entry = catalog.entry(photo) {
            entry.lookForFiles(engine)
            _ = try? catalog.note(entry, of: photo)
        }
        if let id = DocumentID(photo) { noteChange(of: id) }
    }

    func readAgain(_ id: DocumentID) async throws { try await read(id) }

    /// Reads documents again and tells the screens.
    func refresh(_ ids: some Sequence<DocumentID>) async throws {
        for id in ids { try await read(id) }
        await publish()
    }

    func publish() async {
        guard !isIncomplete else { return }
        for device in catalog.devicesToName() { _ = await name(of: device) }
        catalog.index.write(.progress, progress)
        var (state, hasNewPhotos) = catalog.state(names: names)
        if catalog.index.hasFailed { return replaceIndex() }
        measure()
        status.uploadsOnCellular = uploadsOnCellular
        state.sync = status
        let looks = looks()
        state.tagging = Tagging(isOn: catalog.library.findsTags, look: looks.tags)
        state.faceFinding = FaceFinding(isOn: catalog.library.faceRound.map { !$0.isEmpty }, isPossible: configuration.faceFinder != nil, look: looks.faces)
        broadcast.send(state, isNew: hasNewPhotos)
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

    /// The name of a device that is or was in the library.
    func name(of device: String) async -> String? {
        if names[device] == nil, let writer = await engine.writer(device) { names[device] = (writer.name, Self.kind(writer.kind)) }
        return names[device]?.name
    }

    static func kind(_ text: String) -> Device.Kind { text == "iphone" ? .phone : text == "ipad" ? .pad : .mac }
    static func text(_ kind: Device.Kind) -> String { kind == .phone ? "iphone" : kind == .pad ? "ipad" : "mac" }

    /// An entry for the screens, which may ask while the index is replaced.
    private func find(_ photo: String) async throws -> PhotoEntry {
        if let entry = catalog.entry(photo) { return entry }
        guard await recoverIndex() else { throw LibraryError.notFound }
        return try entry(photo)
    }

    func entry(_ id: String) throws -> PhotoEntry {
        guard let entry = catalog.entry(id) else { throw LibraryError.notFound }
        return entry
    }

    func documentID(_ text: String) throws -> DocumentID {
        guard let id = DocumentID(text) else { throw LibraryError.notFound }
        return id
    }

    // MARK: Pictures

    public func picture(of photo: String, edit: EditID?, size: PictureSize) async throws -> Data {
        let entry = try await find(photo)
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
        let entry = try await find(photo)
        let render = entry.photo.shown.flatMap { $0.steps == nil ? entry.blobs["render." + $0.id] : nil }
        guard let reference = render ?? entry.blobs["original"] else { throw LibraryError.notFound }
        let type = render == nil ? nil : entry.photo.shownEdit.flatMap { entry.finished[$0] }
        return try await copy(reference, of: entry.photo, type: type)
    }

    public func liveVideo(of photo: String) async throws -> URL {
        let entry = try await find(photo)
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
        checkKept()
        Task.detached(priority: .utility) { ReadableCopies.deleteOld() }
        watching = Task { [weak self, connections = configuration.connection()] in
            for await connection in connections { await self?.note(connection) }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.lookAfter()
                if let nap = await self?.nap(.seconds(60)) { try? await nap.value } else if self == nil { return }
            }
        }
    }

    private func lookAfter() async {
        isAwake = false
        _ = await recoverIndex()
        // It can't change anything until it has read the library it joined.
        guard await engine.phase != .catchingUp else { return }
        try? await tidy()
        startLooking()
        keepState()
        keepSometimes()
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
        askForSync()
    }

    /// Says that it's time to sync.
    func askForSync() { edited.yield() }

    /// Stops everything and lets go of the folder.
    public func close() async {
        await stop()
        await engine.close()
        catalog.index.close()
    }

    private func stop() async {
        loop?.cancel()
        watching?.cancel()
        checking?.cancel()
        replacing?.cancel()
        sleeper?.cancel()
        await loop?.value
        await watching?.value
        await checking?.value
        await replacing?.value
        loop = nil
        await uploads.stop()
        await downloads.stop()
        await looking.stop()
        await sorting.stop()
        await grouping.stop()
        await arriving.stop()
        await keeping.stop()
        await keepingState.stop()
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
        let old = catalog.photos.filter { $0.trashed.map { $0 < limit } ?? false }.compactMap { DocumentID($0.id) }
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
    private var sent = 0
    private var listeners: [UUID: AsyncStream<LibraryState>.Continuation] = [:]

    /// - Parameter isNew: whether it's surely another than the last one. To
    ///   compare all photos takes a while.
    func send(_ state: LibraryState, isNew: Bool) {
        lock.withLock {
            guard isNew || state != last else { return }
            last = state
            sent += 1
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
    /// How many states there were.
    var count: Int { lock.withLock { sent } }
}
