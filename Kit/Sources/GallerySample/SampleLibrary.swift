import Foundation
import GalleryModel

/// A library in memory. It behaves like the real one, but nothing is stored
/// and there is no other device.
public actor SampleLibrary: Library {
    private var state: LibraryState
    private var pictures: [EntityID: Picture]
    /// What was done to make an imported finished picture, which the person never sees.
    private let finished: [EditID: EditSteps]
    private let render: PictureRenderer
    /// The photos that came from another app, by their IDs there.
    private var outside: [OutsidePhoto.ID: EntityID] = [:]
    /// The tags that the app found, while they don't show.
    private var hiddenTags: [EntityID: Set<String>] = [:]
    private var watchers: [UUID: AsyncStream<LibraryState>.Continuation] = [:]

    enum Picture: Sendable {
        case drawn(String)
        case file(Data)
    }

    init(content: SampleContent, render: @escaping PictureRenderer) {
        state = content.state
        pictures = content.pictures
        finished = content.finished
        self.render = render
    }

    /// - Parameter filled: With the drawn photos, or empty.
    /// - Parameter findsFaces: Adds faces that wait for a name.
    public init(
        filled: Bool, notices: [SyncNotice] = [], findsFaces: Bool = false, render: @escaping PictureRenderer
    ) {
        var content = filled ? SampleContent.drawn() : .empty()
        if findsFaces { content.addFaces() }
        content.state.sync.notices = notices
        self.init(content: content, render: render)
    }

    // MARK: Reading

    public nonisolated func updates() -> AsyncStream<LibraryState> {
        let (stream, continuation) = AsyncStream.makeStream(of: LibraryState.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.onTermination = { _ in Task { await self.stopWatching(id) } }
        Task { await self.watch(id, continuation) }
        return stream
    }

    private func watch(_ id: UUID, _ continuation: AsyncStream<LibraryState>.Continuation) {
        watchers[id] = continuation
        continuation.yield(state)
    }

    private func stopWatching(_ id: UUID) { watchers[id] = nil }

    private func publish() {
        state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        for watcher in watchers.values { watcher.yield(state) }
    }

    public func picture(of photo: EntityID, edit: EditID?, size: PictureSize) async throws -> Data {
        guard let entry = state.photos.first(where: { $0.id == photo }) else { throw LibraryError.notFound }
        let original = try data(of: photo)
        guard let edit else { return try await render(original, EditSteps(), size.longestSide) }
        guard let version = entry.edits.first(where: { $0.id == edit }) else { throw LibraryError.notFound }
        guard let steps = version.steps else {
            return try await render(original, finished[edit] ?? EditSteps(), size.longestSide)
        }
        var base = original
        if let from = version.base { base = try await render(original, finished[from] ?? EditSteps(), 2048) }
        return try await render(base, steps, size.longestSide)
    }

    private func data(of photo: EntityID) throws -> Data {
        switch pictures[photo] {
        case .drawn(let name): try SampleContent.picture(named: name)
        case .file(let data): data
        case nil: throw LibraryError.notFound
        }
    }

    public func original(of photo: EntityID) async throws -> URL {
        guard let entry = state.photos.first(where: { $0.id == photo }) else { throw LibraryError.notFound }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: entry.name)
        var data = try data(of: photo)
        if let shown = entry.shown, shown.steps == nil {
            data = try await render(data, finished[shown.id] ?? EditSteps(), max(entry.width, entry.height))
        }
        try data.write(to: url)
        return url
    }

    public func release(_ url: URL) async {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    // MARK: Exporting

    public nonisolated func exportFiles(_ selection: ExportSelection, to folder: URL) -> AsyncThrowingStream<
        ExportProgress, any Error
    > {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    let exporter = Exporter(state: await self.state, now: Date()) { try await self.files(of: $0) }
                    try await exporter.export(selection, to: folder) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func files(of photo: Photo) throws -> [ExportFile] {
        let original = try data(of: photo.id)
        var files = [ExportFile(.original) { try original.write(to: $0) }]
        if let edit = photo.shownEdit {
            files.append(
                ExportFile(.edited(fileExtension: "jpg")) { url in
                    try await self.picture(of: photo.id, edit: edit, size: .preview).write(to: url)
                })
        }
        return files
    }

    // MARK: Importing

    public nonisolated func importFiles(_ urls: [URL]) -> AsyncThrowingStream<ImportProgress, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let files = Self.files(in: urls)
                var progress = ImportProgress(done: 0, total: files.count)
                continuation.yield(progress)
                for file in files {
                    do {
                        progress.added.append(try await self.add(file))
                    } catch {
                        progress.failed.append(.init(name: file.lastPathComponent, reason: error.localizedDescription))
                    }
                    progress.done += 1
                    continuation.yield(progress)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func files(in urls: [URL]) -> [URL] {
        let types: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff"]
        return urls.flatMap { url -> [URL] in
            guard url.hasDirectoryPath else { return [url] }
            let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            return (inside?.compactMap { $0 as? URL } ?? []).filter { types.contains($0.pathExtension.lowercased()) }
        }
    }

    private func add(_ file: URL) throws -> EntityID {
        let data = try Data(contentsOf: file)
        let id = "photo:\(UUID().uuidString)"
        pictures[id] = .file(data)
        state.photos.append(
            Photo(
                id: id, name: file.lastPathComponent, width: 0, height: 0, originalBytes: Int64(data.count),
                added: Date()))
        count(data)
        publish()
        return id
    }

    public func imported(from contents: OutsideContents) -> Set<OutsidePhoto.ID> {
        Set(contents.photos.map(\.id)).intersection(outside.keys)
    }

    func take(_ photo: OutsidePhoto, _ data: Data) {
        let id = "photo:\(UUID().uuidString)"
        outside[photo.id] = id
        pictures[id] = .file(data)
        state.photos.append(
            Photo(
                id: id, name: photo.name, kind: photo.kind, width: 0, height: 0, originalBytes: Int64(data.count),
                added: Date(), taken: photo.taken.map { CaptureDate(date: $0, offset: photo.offset ?? 0) },
                place: photo.place, caption: photo.caption ?? "", isFavorite: photo.isFavorite,
                isHidden: photo.isHidden, tags: photo.tags))
        count(data)
        publish()
    }

    /// Every original of the sample is on this device.
    private func count(_ data: Data) {
        state.sync.libraryBytes += Int64(data.count)
        state.sync.localBytes += Int64(data.count)
    }

    /// Adds the albums that aren't there yet, with the photos that are.
    func take(_ albums: [OutsideAlbum]) {
        func id(_ album: String) -> EntityID { "album:outside-\(album.replacingOccurrences(of: ":", with: "-"))" }
        for (index, album) in albums.enumerated() {
            let photos = album.photos.compactMap { outside[$0] }
            state.albums.removeAll { $0.id == id(album.id) }
            state.albums.append(
                Album(
                    id: id(album.id), name: album.name, kind: album.kind, parent: album.parent.map(id),
                    order: "z\(index + 100)", cover: album.cover.flatMap { outside[$0] }, photos: photos))
        }
        publish()
    }

    // MARK: Changing

    public func perform(_ change: LibraryChange) async throws {
        switch change {
        case .setFavorite(let ids, let on): try edit(ids) { $0.isFavorite = on }
        case .setHidden(let ids, let on): try edit(ids) { $0.isHidden = on }
        case .addTag(let ids, let tag):
            try edit(ids) {
                if !$0.tags.contains(tag) { $0.tags.append(tag) }
                $0.foundTags.remove(tag)
            }
        case .removeTag(let ids, let tag):
            try edit(ids) {
                $0.tags.removeAll { $0 == tag }
                $0.foundTags.remove(tag)
            }
        case .setFindsTags(let on):
            state.tagging.isOn = on
            for index in state.photos.indices {
                let photo = state.photos[index]
                if on {
                    let found = (hiddenTags.removeValue(forKey: photo.id) ?? []).subtracting(photo.tags)
                    state.photos[index].foundTags = found
                    state.photos[index].tags += found.sorted()
                } else if !photo.foundTags.isEmpty {
                    hiddenTags[photo.id] = photo.foundTags
                    state.photos[index].tags.removeAll(where: photo.foundTags.contains)
                    state.photos[index].foundTags = []
                }
            }
        case .setTaken(let id, let date): try edit([id]) { $0.taken = date }
        case .setPlace(let id, let place): try edit([id]) { $0.place = place }
        case .setCaption(let id, let text): try edit([id]) { $0.caption = text }
        case .saveEdit(let id, let steps, let base):
            let version = PhotoEdit(id: UUID().uuidString, steps: steps, base: base, author: here)
            try edit([id]) {
                $0.edits.append(version)
                $0.shownEdit = version.id
            }
        case .showEdit(let id, let version):
            try edit([id]) { photo in
                guard version == nil || photo.edits.contains(where: { $0.id == version }) else { return }
                photo.shownEdit = version
            }
        case .trash(let ids): try edit(ids) { $0.trashed = Date() }
        case .restore(let ids): try edit(ids) { $0.trashed = nil }
        case .erase(let ids): erase(Set(ids))
        case .makeAlbum(let id, let name, let kind, let parent):
            let last = state.albums.map(\.order).max() ?? ""
            state.albums.append(Album(id: id, name: name, kind: kind, parent: parent, order: last + "n"))
        case .renameAlbum(let id, let name): try editAlbum(id) { $0.name = name }
        case .moveAlbum(let id, let parent):
            guard parent.map({ !state.isAlbum($0, inside: id) }) ?? true else {
                throw LibraryError.failed("A folder can’t go inside itself.")
            }
            try editAlbum(id) { $0.parent = parent }
        case .deleteAlbum(let id):
            let gone = Set(state.albums.map(\.id).filter { state.isAlbum($0, inside: id) })
            state.albums.removeAll { gone.contains($0.id) }
            state.reviews.removeAll { $0.album.map(gone.contains) ?? false }
        case .addToAlbum(let id, let photos):
            try editAlbum(id) { album in album.photos += photos.filter { !album.photos.contains($0) } }
        case .removeFromAlbum(let id, let photos): try editAlbum(id) { $0.photos.removeAll(where: photos.contains) }
        case .setAlbumCover(let id, let photo): try editAlbum(id) { $0.cover = photo }
        case .addPerson(let ids, let choice):
            let person = try person(choice)
            try edit(ids) { if !$0.people.contains(person) { $0.people.append(person) } }
        case .removePerson(let ids, let person, let choice):
            let instead = try choice.map(self.person)
            try edit(ids) { photo in
                guard photo.people.contains(person) else { return }
                photo.people.removeAll { $0 == person }
                for index in photo.faces.indices where photo.faces[index].person == person {
                    photo.faces[index].person = instead
                    photo.faces[index].isGuess = false
                }
                if let instead, !photo.people.contains(instead) { photo.people.append(instead) }
            }
            try editPerson(person) { if let cover = $0.cover, ids.contains(cover) { $0.cover = nil } }
        case .addFace(let id, let face, let area, let choice):
            let person = try person(choice)
            try edit([id]) {
                $0.faces.append(Face(id: face, area: area))
                Self.name(face, person, on: &$0)
            }
        case .nameFace(let id, let face, let choice):
            let person = try person(choice)
            try edit([id]) { Self.name(face, person, on: &$0) }
        case .unnameFace(let id, let face): try edit([id]) { Self.name(face, nil, on: &$0) }
        case .removeFace(let id, let face):
            try edit([id]) {
                Self.name(face, nil, on: &$0)
                $0.faces.removeAll { $0.id == face }
            }
        case .nameFaces(let faces, let choice):
            let person = try person(choice)
            for face in faces { try edit([face.photo]) { Self.name(face.face, person, on: &$0) } }
            settle(faces)
        case .removeFaces(let faces):
            for face in faces { try edit([face.photo]) { $0.faces.removeAll { $0.id == face.face } } }
            settle(faces)
        case .setFindsFaces(let on):
            state.faceFinding.isOn = on
            if !on { state.faceGroups = [] }
        case .renamePerson(let id, let name): try editPerson(id) { $0.name = name }
        case .setPersonHidden(let id, let on): try editPerson(id) { $0.isHidden = on }
        case .setPersonFeatured(let id, let on): try editPerson(id) { $0.isFeatured = on }
        case .setPersonCover(let id, let photo): try editPerson(id) { $0.cover = photo }
        case .mergePeople(let into, let from): merge(from, into: into)
        case .setMemoriesHidden(let ids, true): state.hiddenMemories.formUnion(ids)
        case .setMemoriesHidden(let ids, false): state.hiddenMemories.subtract(ids)
        case .answer(let id, let answer): try self.answer(id, answer)
        }
        publish()
    }

    private var here: Author {
        let device = state.devices.first { $0.isThisDevice }
        return Author(device: device?.name ?? "This device", deviceKind: device?.kind ?? .mac, date: Date())
    }

    private func edit(_ ids: [EntityID], _ change: (inout Photo) -> Void) throws {
        let wanted = Set(ids)
        guard state.photos.contains(where: { wanted.contains($0.id) }) else { throw LibraryError.notFound }
        for index in state.photos.indices where wanted.contains(state.photos[index].id) {
            change(&state.photos[index])
        }
    }

    private func editAlbum(_ id: EntityID, _ change: (inout Album) -> Void) throws {
        guard let index = state.albums.firstIndex(where: { $0.id == id }) else { throw LibraryError.notFound }
        change(&state.albums[index])
    }

    private func editPerson(_ id: EntityID, _ change: (inout Person) -> Void) throws {
        guard let index = state.people.firstIndex(where: { $0.id == id }) else { throw LibraryError.notFound }
        change(&state.people[index])
    }

    /// The person's ID. Someone new comes into the library first.
    private func person(_ choice: PersonChoice) throws -> EntityID {
        switch choice {
        case .known(let id):
            guard state.people.contains(where: { $0.id == id }) else { throw LibraryError.notFound }
            return id
        case .new(let id, let name):
            state.people.append(Person(id: id, name: name))
            return id
        }
    }

    private static func name(_ face: String, _ person: EntityID?, on photo: inout Photo) {
        guard let index = photo.faces.firstIndex(where: { $0.id == face }) else { return }
        let before = photo.faces[index].person
        photo.faces[index].person = person
        photo.faces[index].isGuess = false
        if let before, !photo.faces.contains(where: { $0.person == before }) { photo.people.removeAll { $0 == before } }
        if let person, !photo.people.contains(person) { photo.people.append(person) }
    }

    /// Takes faces out of the groups that wait for a name.
    private func settle(_ faces: [FaceRef]) {
        for index in state.faceGroups.indices { state.faceGroups[index].faces.removeAll(where: faces.contains) }
        state.faceGroups.removeAll { $0.faces.isEmpty }
    }

    private func erase(_ ids: Set<EntityID>) {
        state.photos.removeAll { ids.contains($0.id) }
        for index in state.albums.indices { state.albums[index].photos.removeAll(where: ids.contains) }
        state.reviews.removeAll { $0.photo.map(ids.contains) ?? false }
        for id in ids { pictures[id] = nil }
    }

    private func merge(_ from: EntityID, into: EntityID) {
        for index in state.photos.indices where state.photos[index].people.contains(from) {
            state.photos[index].people.removeAll { $0 == from || $0 == into }
            state.photos[index].people.append(into)
            for face in state.photos[index].faces.indices where state.photos[index].faces[face].person == from {
                state.photos[index].faces[face].person = into
            }
        }
        state.people.removeAll { $0.id == from }
    }

    private func answer(_ id: String, _ answer: ReviewAnswer) throws {
        // Another device may have answered first.
        guard let review = state.reviews.first(where: { $0.id == id }) else { return }
        switch (review.question, answer) {
        case (.edits(let photo, let options, _), .useEdit(let version)) where options.contains(version):
            try edit([photo]) { $0.shownEdit = version == PhotoEdit.original ? nil : version }
        case (.edits(let photo, _, let combined?), .combineEdits):
            let version = PhotoEdit(id: UUID().uuidString, steps: combined, author: here)
            try edit([photo]) {
                $0.edits.append(version)
                $0.shownEdit = version.id
            }
        case (.edits(let photo, let options, _), .keepBothEdits):
            guard var copy = state.photos.first(where: { $0.id == photo }) else { throw LibraryError.notFound }
            copy = copy.copy(id: "photo:\(UUID().uuidString)")
            let other = options.first { $0 != copy.shownEdit ?? PhotoEdit.original }
            copy.shownEdit = other == PhotoEdit.original ? nil : other
            pictures[copy.id] = pictures[photo]
            state.photos.append(copy)
            for index in state.albums.indices {
                if let place = state.albums[index].photos.firstIndex(of: photo) {
                    state.albums[index].photos.insert(copy.id, at: place + 1)
                }
            }
        case (.details(let photo, let options), .useDetails(let taken, let place, let caption)):
            try edit([photo]) {
                if let option = options.taken.first(where: { $0.id == taken }) { $0.taken = option.value }
                if let option = options.place.first(where: { $0.id == place }) { $0.place = option.value }
                if let option = options.caption.first(where: { $0.id == caption }) { $0.caption = option.value }
            }
        case (.deleted, .keepPhoto): break
        case (.deleted(let photo, _, _, _), .deletePhoto): try edit([photo]) { $0.trashed = Date() }
        case (.personName(let person, let options), .useName(let name)):
            guard let option = options.first(where: { $0.id == name }) else { throw LibraryError.notFound }
            try editPerson(person) { $0.name = option.value }
        case (.deletedAlbum, .keepAlbum): break
        case (.deletedAlbum(let album, _, _), .deleteAlbum):
            state.albums.removeAll { $0.id == album }
            for index in state.albums.indices where state.albums[index].parent == album {
                state.albums[index].parent = nil
            }
        case (.samePerson(let one, let other), .mergePeople): merge(other, into: one)
        case (.samePerson, .keepPeopleApart): break
        default: throw LibraryError.failed("That doesn’t answer this question.")
        }
        state.reviews.removeAll { $0.id == id }
    }

    // MARK: Devices

    public func sync() async throws {
        state.sync.phase = .syncing
        publish()
        try await Task.sleep(for: .seconds(1))
        state.sync.phase = .idle
        state.sync.lastSync = Date()
        publish()
    }

    public func setKeepsOriginals(_ keeps: Bool) async throws {
        state.sync.storage.keepsOriginals = keeps
        if keeps {
            for index in state.photos.indices { state.photos[index].onDevice = .all }
            state.sync.localBytes = state.sync.libraryBytes
            state.sync.storage.freeable = state.sync.libraryBytes
        }
        publish()
    }

    public func freeUpSpace() async throws -> Int64 {
        for index in state.photos.indices { state.photos[index].onDevice.remove(.original) }
        let freed = state.sync.storage.freeable
        state.sync.localBytes -= freed
        state.sync.storage.freeable = 0
        publish()
        return freed
    }

    public func pairingCode() async throws -> PairingCode {
        PairingCode(text: "SAMPLE-CODE", expires: Date().addingTimeInterval(600))
    }

    public func joinRequest() async throws -> JoinRequest {
        try await Task.sleep(for: .seconds(4))
        return JoinRequest(id: UUID().uuidString, device: "New iPhone", deviceKind: .phone, number: SampleOpener.number)
    }

    public func approve(_ request: JoinRequest) async throws {
        state.devices.append(Device(id: request.id, name: request.device, kind: request.deviceKind, lastSeen: Date()))
        publish()
    }

    public func decline(_ request: JoinRequest) async {}

    public func removeDevice(_ id: String) async throws {
        state.devices.removeAll { $0.id == id && !$0.isThisDevice }
        settle { if case .held(id, _) = $0 { true } else { false } }
    }

    public func trustDevice(_ id: String) async throws {
        settle { if case .held(id, _) = $0 { true } else { false } }
    }

    public func keepThisList() async throws { settle { $0 == .disputed } }

    public func settleDevices(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws {
        try await checkRecoveryCode(code)
        settle { $0 == .disputed }
    }

    public func dismiss(_ notice: SyncNotice) async throws { settle { $0 == notice } }

    private func settle(_ isSettled: (SyncNotice) -> Bool) {
        state.sync.notices.removeAll(where: isSettled)
        publish()
    }

    public func checkRecoveryCode(_ code: String) async throws {
        guard !code.isEmpty else { throw LibraryError.wrongCode }
    }

    public func changeRecoveryCode(from current: String, to new: String) async throws {}
}

/// Gives out sample libraries. Joining gives the filled one.
public struct SampleOpener: LibraryOpener {
    static let number = "482 913"
    private let startsFilled: Bool
    private let notices: [SyncNotice]
    private let findsFaces: Bool
    private let render: PictureRenderer

    /// - Parameters:
    ///   - startsFilled: Skips the first launch and opens the filled library.
    ///   - notices: What sync has to say to the person.
    ///   - findsFaces: Has faces that wait for a name.
    public init(
        startsFilled: Bool, notices: [SyncNotice] = [], findsFaces: Bool = false, render: @escaping PictureRenderer
    ) {
        self.findsFaces = findsFaces
        self.notices = notices
        self.startsFilled = startsFilled
        self.render = render
    }

    public func open() async throws -> (any Library)? {
        startsFilled ? SampleLibrary(filled: true, notices: notices, findsFaces: findsFaces, render: render) : nil
    }

    public func newRecoveryCode() async -> String { "SAMPLE-ONLY-NOT-A-REAL-CODE" }

    public func startEmpty(savedCode: String) async throws -> any Library {
        SampleLibrary(filled: false, render: render)
    }

    public func requestToJoin(code: String) async throws -> String {
        guard !code.isEmpty else { throw LibraryError.wrongCode }
        return Self.number
    }

    public func confirmJoin() async throws -> any Library { SampleLibrary(filled: true, render: render) }
    public func recover(code: String, list: DeviceList.ID?, acceptingLosses: Bool) async throws -> any Library {
        guard !code.isEmpty else { throw LibraryError.wrongCode }
        return SampleLibrary(filled: true, render: render)
    }
}
