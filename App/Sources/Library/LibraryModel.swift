import Foundation
import GalleryMemories
import GalleryModel
import GalleryPlaces
import Observation

/// Which photos a grid shows, and in which order the viewer pages through them.
enum PhotoSource: Hashable, Sendable {
    case all
    case favorites
    case hidden
    case trashed
    case month(PhotoMonth.ID)
    /// An album, or a folder with everything in it.
    case album(EntityID)
    case person(EntityID)
    /// With the tags below it.
    case tag(String)
    case memory(Memory.ID)
    /// A town or a country.
    case place(PhotoPlace.ID)
    /// A pin on the map.
    case spot(PhotoSpot)
    case search(PhotoSearch)
}

/// The library's state, sorted for the screens.
@MainActor @Observable
final class LibraryModel {
    @ObservationIgnored let library: any Library
    @ObservationIgnored let pictures: PictureCache
    @ObservationIgnored let faces: FacePictures
    let memories = MemoriesModel()
    let places = PlacesModel()
    let missing = MissingPlacesModel()
    let contacts: ContactsModel
    let inPeople: PeopleModel
    let orders: SortOrders
    let sharing = Sharing()
    private(set) var index = LibraryIndex() {
        didSet {
            version += 1
            searcher.forgetTexts()
        }
    }
    /// Another one for each new `index`.
    private(set) var version = 0
    @ObservationIgnored let searcher = Searcher()
    /// The library's last state, and the person's changes that it may lack.
    @ObservationIgnored private var changes = WaitingChanges()
    /// Works out the index. It starts over when something changed meanwhile.
    @ObservationIgnored private var arranging: Task<Void, Never>?
    @ObservationIgnored private var arranged = 0
    private(set) var isLoaded = false
    /// Whether the next state may be the one that it was prepared with.
    @ObservationIgnored private var isPrepared = false
    private(set) var importing: ImportProgress?
    private(set) var exporting: ExportProgress?
    #if os(iOS)
        /// The memory whose slideshow is over everything.
        var playing: Memory?
    #endif
    /// How the last export went, until the person closes it.
    var exported: ExportProgress?
    /// What to export, while the person picks a folder for it.
    var toExport: ExportSelection?
    @ObservationIgnored private var export: Task<Void, Never>?
    /// A sentence about what went wrong last, until the person closes it.
    var failure: String?
    /// What gets a new name, while the person types it.
    var renaming: Renaming?
    /// An album or a folder to make, while the person types its name.
    var making: NewAlbum?
    /// Faces to name or check, while the person does it.
    var asking: FaceQuestion?
    /// Photos to take a person off.
    var wrongPhotos: WrongPhotos?
    /// Someone to choose a picture for.
    var choosingPicture: Person?
    /// Someone to link to a contact.
    var linking: Person?
    /// Someone to link to the People app.
    var linkingInPeople: Person?
    /// Everyone that a link from the People app may mean, until the person picks one.
    var whoIsMeant: [Person] = []
    /// A contact whose card is open.
    var showingContact: Contact?
    /// A change that can't be taken back, until the person says yes or no.
    var question: Question?

    enum Renaming {
        case album(Album)
        case person(Person)

        var name: String {
            switch self {
            case .album(let album): album.name
            case .person(let person): person.name
            }
        }

        func change(to name: String) -> LibraryChange {
            switch self {
            case .album(let album): .renameAlbum(album.id, name)
            case .person(let person): .renamePerson(person.id, name)
            }
        }
    }

    struct NewAlbum {
        var kind = Album.Kind.album
        var parent: EntityID?
    }

    struct Question {
        var title: String
        var message: String
        var action: String
        var change: LibraryChange
    }

    var state: LibraryState { index.state }

    init(
        _ library: any Library, addressBook: any AddressBook, inPeople: PeopleModel = PeopleModel(),
        orders: SortOrders = SortOrders()
    ) {
        self.library = library
        self.orders = orders
        self.inPeople = inPeople
        contacts = ContactsModel(addressBook)
        pictures = PictureCache(library)
        faces = FacePictures(library)
    }

    /// Works out everything that the first screens show, so that nothing comes
    /// in later when the library opens on them.
    func prepare() async {
        var updates = library.updates().makeAsyncIterator()
        guard !isLoaded, let state = await updates.next() else { return }
        async let isRemembered: Void = memories.prepare(state)
        async let isPlaced: Void = places.prepare(state)
        let index = await LibraryIndex(state)
        await isPlaced
        await isRemembered
        self.index = index
        changes.receive(state)
        (isLoaded, isPrepared) = (true, true)
        missing.update(state)
    }

    /// The library is open and not only what it was left with (`LibrarySource`).
    func hasOpened() {
        faces.prepare(state)
    }

    /// Follows the library until the task ends.
    func follow() async {
        for await state in library.updates() {
            defer { isPrepared = false }
            changes.receive(state)
            // To compare two large ones takes a while.
            if isPrepared, await Task.detached(operation: { [old = index.state] in state == old }).value { continue }
            await arrange()
            isLoaded = true
            faces.prepare(state)
        }
    }

    /// Has the screens show the library's last state with the person's changes.
    private func arrange() async {
        arranged += 1
        if arranging == nil {
            arranging = Task {
                var done = 0
                while done != arranged {
                    done = arranged
                    let index = await LibraryIndex(changes)
                    if done == arranged { show(index) }
                }
                arranging = nil
            }
        }
        await arranging?.value
    }

    private func show(_ index: LibraryIndex) {
        self.index = index
        orders.forgetSorted()
        memories.update(index.state)
        // This also looks up the name of every place, so that the first search
        // doesn't have to.
        places.update(index.state)
        missing.update(index.state)
    }

    // MARK: Looking up

    /// The photos of a source before the person sorted them, for what needs no
    /// order. Screens use `photos(in:)`.
    func unsorted(in source: PhotoSource) -> [Photo] {
        switch source {
        case .all: index.grid
        case .month(let id): index.months.first { $0.id == id }?.photos ?? []
        case .favorites: index.grid.filter(\.isFavorite)
        case .hidden: state.photos.filter { $0.isHidden && $0.trashed == nil }
        case .trashed: state.photos.filter { $0.trashed != nil }
        case .album(let id):
            index.photosOfFolder[id] ?? (index.albums[id]?.photos ?? []).compactMap { index.photos[$0] }.browsable
        case .person(let id): index.photosOfPerson[id] ?? []
        case .tag(let tag): index.grid.filter { $0.hasTag(tag) }
        case .memory(let id): (memories[id]?.photos ?? []).compactMap { index.photos[$0] }.browsable
        case .place(let id): (places.found[id]?.photos ?? []).compactMap { index.photos[$0] }.browsable
        case .spot(let spot): spot.photos.compactMap { index.photos[$0] }.browsable
        case .search(let search): searcher.photos(for: search, in: index, version: version)
        }
    }

    /// People with photos to show, featured ones first, then by how many photos they're in.
    var visiblePeople: [Person] {
        func count(_ person: Person) -> Int { index.photosOfPerson[person.id]?.count ?? 0 }
        return state.people.filter { !$0.isHidden && !$0.name.isEmpty && count($0) > 0 }.sorted {
            ($0.isFeatured ? 1 : 0, count($0), $1.name) > ($1.isFeatured ? 1 : 0, count($1), $0.name)
        }
    }

    /// Whether to ask if the app may look for faces.
    var asksAboutFaces: Bool {
        state.faceFinding.isPossible && state.faceFinding.isOn == nil && !index.grid.isEmpty
    }

    /// The album's cover, or its first photo. A folder shows the first cover in it.
    func cover(of album: Album) -> Photo? { cover(of: album, depth: 0) }

    private func cover(of album: Album, depth: Int) -> Photo? {
        if let cover = album.cover, let photo = index.photos[cover], photo.trashed == nil { return photo }
        if album.kind == .album, let first = album.photos.first(where: { index.photos[$0]?.isBrowsable ?? false }) {
            return index.photos[first]
        }
        // Folders can contain each other after two devices moved them.
        guard depth < 8 else { return nil }
        for child in state.albums(in: album.id) {
            if let photo = cover(of: child, depth: depth + 1) { return photo }
        }
        return nil
    }

    func cover(of person: Person) -> Photo? {
        if let cover = person.cover.flatMap({ index.photos[$0] }) { return cover }
        let photos = index.photosOfPerson[person.id] ?? []
        return photos.first { photo in photo.faces.contains { $0.person == person.id } } ?? photos.first
    }

    /// Who the person may mean while they type a name. Someone with exactly
    /// this name comes first, then those in the most photos.
    func people(matching text: String, without: [EntityID] = []) -> [Person] {
        let text = text.trimmingCharacters(in: .whitespaces)
        func count(_ person: Person) -> Int { index.photosOfPerson[person.id]?.count ?? 0 }
        func isSame(_ person: Person) -> Bool { person.isCalled(text) }
        func fits(_ person: Person) -> Bool {
            if text.isEmpty { return !person.isHidden && count(person) > 0 }
            return isSame(person) || !person.isHidden && person.isName(for: text)
        }
        return state.people.filter { !$0.name.isEmpty && !without.contains($0.id) && fits($0) }.sorted {
            (isSame($0) ? 1 : 0, count($0), $1.name) > (isSame($1) ? 1 : 0, count($1), $0.name)
        }
    }

    /// Contacts who aren't in the library yet, for the same text.
    func newContacts(matching text: String) -> [Contact] {
        contacts.book.newContacts(matching: text, people: state.people)
    }

    /// The same from the People app.
    func newInPeople(matching text: String) -> [PeopleEntry] {
        inPeople.book.newEntries(matching: text, people: state.people)
    }

    // MARK: Changing

    /// How many changes the library is making.
    @ObservationIgnored private(set) var changing = 0

    /// The screens show most changes at once, and take them back when the
    /// library can't make them.
    @discardableResult
    func perform(_ change: LibraryChange) async -> Bool { await perform([change], inParts: [change]) == 1 }

    /// Makes changes to many photos in parts, so that other changes get between
    /// them. The screens show them whole at once.
    /// - Returns: how many parts it made. It's fewer when one failed, or when the
    ///   task was canceled.
    func perform(_ whole: [LibraryChange], inParts parts: [LibraryChange]) async -> Int {
        changing += 1
        defer { changing -= 1 }
        let ids = whole.map { changes.begin($0, at: Date()) }
        for change in whole { showNow(change) }
        var done = 0
        do {
            for part in parts where done == 0 || !Task.isCancelled {
                try await library.perform(part)
                done += 1
            }
        } catch {
            failure = error.localizedDescription
        }
        if done == parts.count {
            for id in ids { changes.finish(id) }
        } else {
            for id in ids { changes.drop(id) }
            if isLoaded { await arrange() }
        }
        return done
    }

    private func showNow(_ change: LibraryChange) {
        guard isLoaded, let state = state.after(change, at: Date()) else { return }
        if let index = index.after(state) {
            self.index = index
            orders.forgetSorted()
            if arranging == nil { return }
        }
        Task { await arrange() }
    }

    /// The same without waiting, for buttons.
    func send(_ change: LibraryChange) { Task { await perform(change) } }

    /// Does something that isn't a change to the library, for switches.
    func settle(_ work: @escaping @Sendable (any Library) async throws -> Void) {
        Task {
            do { try await work(library) } catch { failure = error.localizedDescription }
        }
    }

    /// Copies photos into a folder that the person picked.
    func export(_ selection: ExportSelection, to folder: URL) {
        guard exporting == nil else { return }
        exporting = ExportProgress(done: 0, total: 0, folder: folder)
        export = Task {
            // The folder can only be written to while access is open.
            let isOpen = folder.startAccessingSecurityScopedResource()
            defer {
                if isOpen { folder.stopAccessingSecurityScopedResource() }
                exporting = nil
            }
            do {
                for try await progress in library.exportFiles(selection, to: folder) { exporting = progress }
                if !Task.isCancelled { exported = exporting }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func stopExporting() { export?.cancel() }

    func importFiles(_ urls: [URL]) async {
        guard importing == nil, !urls.isEmpty else { return }
        importing = ImportProgress(done: 0, total: urls.count)
        #if os(iOS)
            BackgroundSync.goOn(self)
        #endif
        // Files from the picker can only be read while access is open.
        let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            for url in opened { url.stopAccessingSecurityScopedResource() }
            importing = nil
        }
        do {
            for try await progress in library.importFiles(urls) { importing = progress }
            if let failed = importing?.failed, let first = failed.first {
                failure =
                    failed.count == 1
                    ? "\(first.name) wasn’t imported. \(first.reason)"
                    : "\(failed.count) files weren’t imported, such as \(first.name). \(first.reason)"
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}
