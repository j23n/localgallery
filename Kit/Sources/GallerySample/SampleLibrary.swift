import Foundation
import GalleryModel

/// A library in memory. It behaves like the real one, but nothing is stored.
/// ``SampleSync`` has its sync.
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
    /// The faces that a reset forgot, until it has looked at their photos again.
    private var forgottenFaces: [EntityID: [Face]] = [:]
    private var looking: Task<Void, Never>?
    private var watchers: [UUID: AsyncStream<LibraryState>.Continuation] = [:]

    enum Picture: Sendable {
        case drawn(String)
        /// A drawn photo as another shot of the same thing.
        case shot(String, EditSteps)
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
    /// - Parameter similar: How many groups of photos of nearly the same thing to add.
    /// - Parameter missesPlaces: Adds photos of older cameras, which don't know where they were.
    /// - Parameter isLooking: Is halfway through looking for faces and tags, and stays there.
    /// - Parameter pause: Why it doesn't go on with that.
    /// - Parameter isUploading: Is partway through the upload after sync was turned on, and stays there.
    public init(
        filled: Bool, findsFaces: Bool = false, similar: Int = 0, missesPlaces: Bool = false, isLooking: Bool = false, pause: LookPause? = nil,
        isUploading: Bool = false, render: @escaping PictureRenderer
    ) {
        var content = filled ? SampleContent.drawn() : .empty()
        if findsFaces { content.addFaces() }
        if similar > 0 { content.addSimilar(similar) }
        if missesPlaces { content.addMissingPlaces() }
        if isLooking { content.addLooks(pause: pause) }
        if isUploading { content.state.sync.upload = Transfer(done: 6_200_000_000, total: 41_500_000_000) }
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

    func countDown() {
        let step = min(20, state.tagging.look.ready)
        state.tagging.look.ready -= step
        state.tagging.look.done += step
        publish()
    }

    private func stopWatching(_ id: UUID) { watchers[id] = nil }

    private func publish() {
        state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        let gone = Set(state.photos.filter { $0.trashed != nil || $0.isHidden }.map(\.id))
        for index in state.similar.indices { state.similar[index].photos.removeAll(where: gone.contains) }
        state.similar.removeAll { $0.photos.count < 2 }
        for watcher in watchers.values { watcher.yield(state) }
    }

    public func picture(of photo: EntityID, edit: EditID?, size: PictureSize) async throws -> Data {
        guard let entry = state.photos.first(where: { $0.id == photo }) else { throw LibraryError.notFound }
        let original = try data(of: photo)
        guard let edit else {
            var steps = EditSteps()
            if case .shot(_, let own) = pictures[photo] { steps = own }
            return try await render(original, steps, size.longestSide)
        }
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
        case .drawn(let name), .shot(let name, _): try SampleContent.picture(named: name)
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

    public func liveVideo(of photo: EntityID) async throws -> URL {
        guard let entry = state.photos.first(where: { $0.id == photo }), entry.playsLive else { throw LibraryError.notFound }
        let video: URL
        switch pictures[photo] {
        case .drawn(let name), .shot(let name, _): video = try SampleContent.video(named: name)
        case .file, nil: throw LibraryError.notFound
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: entry.name).deletingPathExtension().appendingPathExtension("mov")
        try FileManager.default.copyItem(at: video, to: url)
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

    public func backedUp(from contents: OutsideContents, comparing outside: (any OutsideLibrary)?) -> Set<OutsidePhoto.ID> {
        imported(from: contents)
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

    private func move(_ ids: [EntityID], to spot: AlbumSpot) throws {
        let orders = Album.orders(placing: ids, before: spot.before, among: state.albums(in: spot.parent))
        for (id, order) in orders {
            try editAlbum(id) {
                $0.order = order
                if ids.contains(id) { $0.parent = spot.parent }
            }
        }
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
        case .resetTags(let reset): resetTags(reset)
        case .resetFaces(let reset): resetFaces(reset)
        case .setTaken(let id, let date): try edit([id]) { $0.taken = date }
        case .setTimes(let dates): try edit(Array(dates.keys)) { $0.taken = dates[$0.id] }
        case .setPlace(let ids, let place): try edit(ids) { ($0.place, $0.placeOrigin) = (place, place == nil ? .removed : .person) }
        case .setPlaces(let places): try edit(Array(places.keys)) { ($0.place, $0.placeOrigin) = (places[$0.id], .person) }
        case .forgetPlaces(let ids): try edit(ids) { ($0.place, $0.placeOrigin) = (nil, .file) }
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
        case .chooseSimilar(let keep, let trash):
            if !trash.isEmpty { try edit(trash) { $0.trashed = Date() } }
            state.similar.removeAll { $0.photos.contains(where: keep.contains) }
        case .restore(let ids): try edit(ids) { $0.trashed = nil }
        case .erase(let ids): erase(Set(ids))
        case .makeAlbum(let id, let name, let kind, let parent):
            let last = state.albums.map(\.order).max() ?? ""
            state.albums.append(Album(id: id, name: name, kind: kind, parent: parent, order: last + "n"))
        case .renameAlbum(let id, let name): try editAlbum(id) { $0.name = name }
        case .moveAlbum(let id, let spot):
            guard spot.parent.map({ !state.isAlbum($0, inside: id) }) ?? true else {
                throw LibraryError.failed("A folder can’t go inside itself.")
            }
            try move([id], to: spot)
        case .removeFolder(let id):
            guard let folder = state.albums.first(where: { $0.id == id && $0.kind == .folder }) else {
                throw LibraryError.notFound
            }
            try move(state.albums(in: id).map(\.id), to: AlbumSpot(parent: folder.parent, before: id))
            state.albums.removeAll { $0.id == id }
            state.reviews.removeAll { $0.album == id }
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
        case .checkFaces(let who, let are, let areNot):
            let person = try person(.known(who))
            for face in areNot { try edit([face.photo]) { Self.name(face.face, nil, on: &$0) } }
            for face in are { try edit([face.photo]) { Self.name(face.face, person, on: &$0) } }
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
        case .setPersonContact(let id, let link): try editPerson(id) { $0.contact = link }
        case .setPersonPeopleID(let id, let peopleID): try editPerson(id) { $0.peopleID = peopleID }
        case .mergePeople(let into, let from): merge(from, into: into)
        case .setMemoriesHidden(let ids, true): state.hiddenMemories.formUnion(ids)
        case .setMemoriesHidden(let ids, false): state.hiddenMemories.subtract(ids)
        case .answer(let id, let answer): try self.answer(id, answer)
        }
        publish()
    }

    private var here: Author { Author(device: SampleSync.name, deviceKind: SampleSync.kind, date: Date()) }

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
        case .new(let id, let name, let contact, let peopleID):
            state.people.append(Person(id: id, name: name, contact: contact, peopleID: peopleID))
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
        for index in state.similar.indices { state.similar[index].photos.removeAll(where: ids.contains) }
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
        let old = state.people.first { $0.id == from }
        state.people.removeAll { $0.id == from }
        if let index = state.people.firstIndex(where: { $0.id == into }) {
            state.people[index].contact = state.people[index].contact ?? old?.contact
            state.people[index].peopleID = state.people[index].peopleID ?? old?.peopleID
        }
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

    // MARK: Looking again

    private func resetTags(_ reset: LookReset) {
        for index in state.photos.indices {
            let photo = state.photos[index]
            hiddenTags[photo.id, default: []].formUnion(photo.foundTags)
            state.photos[index].tags.removeAll { reset == .everything || photo.foundTags.contains($0) }
            state.photos[index].foundTags = []
        }
        guard state.tagging.isOn else { return }
        state.tagging.look = LookState(ready: state.photos.count, isRunning: true)
        lookAgain()
    }

    private func resetFaces(_ reset: LookReset) {
        for index in state.photos.indices {
            let faces = state.photos[index].faces, gone = faces.filter { reset == .everything || $0.person == nil || $0.isGuess }
            let named = Set(gone.compactMap(\.person))
            forgottenFaces[state.photos[index].id, default: []] += gone.map { Face(id: $0.id, area: $0.area) }
            state.photos[index].faces.removeAll { face in gone.contains { $0.id == face.id } }
            state.photos[index].people.removeAll { reset == .everything || named.contains($0) }
        }
        state.faceGroups = []
        if reset == .everything {
            state.people = []
            state.reviews.removeAll {
                switch $0.question {
                case .personName, .samePerson: true
                default: false
                }
            }
        }
        guard state.faceFinding.isOn == true else { return }
        state.faceFinding.look = LookState(ready: state.photos.count, isRunning: true)
        lookAgain()
    }

    public func resumeLooking() {
        state.tagging.look.pause = nil
        state.faceFinding.look.pause = nil
        state.tagging.look.isRunning = state.tagging.look.ready > 0
        state.faceFinding.look.isRunning = state.faceFinding.look.ready > 0
        publish()
    }

    /// Finds the same again, a photo at a time.
    private func lookAgain() {
        looking?.cancel()
        looking = Task {
            for id in state.photos.map(\.id) {
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                seeAgain(id)
            }
            state.tagging.look.isRunning = false
            state.faceFinding.look.isRunning = false
            publish()
        }
    }

    private func seeAgain(_ id: EntityID) {
        guard let index = state.photos.firstIndex(where: { $0.id == id }) else { return }
        func step(_ look: inout LookState) -> Bool {
            guard look.isRunning, look.ready > 0 else { return false }
            look.ready -= 1
            look.done += 1
            return true
        }
        if step(&state.tagging.look), let found = hiddenTags.removeValue(forKey: id)?.subtracting(state.photos[index].tags) {
            state.photos[index].foundTags = found
            state.photos[index].tags += found.sorted()
        }
        if step(&state.faceFinding.look) { state.photos[index].faces += forgottenFaces.removeValue(forKey: id) ?? [] }
        publish()
    }

    // MARK: This device's space

    /// There are no files to send.
    public func transfer() async throws {}

    public func setUploadsOnCellular(_ uploads: Bool) async throws {
        state.sync.uploadsOnCellular = uploads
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
}
