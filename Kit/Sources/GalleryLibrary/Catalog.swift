import Foundation
import GalleryModel
import SyncKit

/// Everything read from the documents, and the state that the screens get from
/// it. Every device works out the same from the same documents.
///
/// Most of it stays in the ``CatalogIndex``. In memory is what the screens show
/// and a ``PhotoNote`` for each photo. After a change, only the photos that it's
/// about are worked out again.
final class Catalog {
    private(set) var index: CatalogIndex
    /// Every photo as the screens show it, the newest first.
    var photos: [Photo] {
        catchUp()
        return list
    }
    /// The photos as they were worked out last.
    private var list: [Photo] = []
    /// Whether one was worked out since the screens got them.
    private var hasNewPhotos = false
    private(set) var notes: [String: PhotoNote] = [:]
    private(set) var albums: [String: AlbumEntry] = [:]
    private(set) var people: [String: PersonEntry] = [:]
    private(set) var library = LibraryEntry()
    /// Who the faces without a name are, as far as the app can tell.
    var sorted = FaceSorter.Result() {
        didSet {
            index.write(.faces, sorted)
            groups = nil
        }
    }
    /// Photos of nearly the same thing, also those that the person chose from.
    var similar: [[String]] = [] { didSet { index.write(.similar, similar) } }

    /// The photos to work out again.
    private var changed: Set<String> = []
    /// The dates of photos that went and are still in the list.
    private var gone: [String: Date] = [:]
    /// What the photos were worked out with last.
    private var context = Context()
    /// What there's to ask about each photo.
    private var reviews: [String: [Review]] = [:]
    /// The photos that name a device whose name nobody knows yet.
    private var nameless: [String: Set<String>] = [:]
    /// The devices that the documents name, since the last look.
    private var devices: Set<String> = []
    /// Nil when it has to be worked out again.
    private var groups: [FaceGroup]?

    /// Starts with what the index has.
    init(_ index: CatalogIndex) {
        self.index = index
        guard !index.isNew else { return }
        var photos = index.shown()
        photos.sort { Self.isInOrder($0.photo, $1.photo) }
        list = photos.map(\.photo)
        notes = Dictionary(photos.map { ($0.photo.id, $0.note) }) { first, _ in first }
        albums = index.others(.album, as: AlbumEntry.self)
        people = index.others(.person, as: PersonEntry.self)
        library = index.part(.library, as: LibraryEntry.self) ?? LibraryEntry()
        // In here, neither is written down again.
        sorted = index.part(.faces, as: FaceSorter.Result.self) ?? FaceSorter.Result()
        similar = index.part(.similar, as: [[String]].self) ?? []
        context = Context(self, names: [:])
        // Another device may have got another name.
        changed = Set(notes.filter { $0.value.flags.contains(.namesDevices) }.keys)
        for entry in albums.values { note(entry.comeback?.by, entry.comeback?.change) }
        for entry in people.values { entry.contest?.writers.values.forEach { note($0) } }
        for id in changed { if let entry = index.entry(id) { noteDevices(entry) } }
    }

    /// Starts over with another index, which is still empty.
    func startOver(_ index: CatalogIndex) {
        self.index = index
        (list, notes, albums, people, library) = ([], [:], [:], [:], LibraryEntry())
        (changed, gone, context, reviews, nameless, groups) = ([], [:], Context(), [:], [:], nil)
        (sorted, similar) = (FaceSorter.Result(), [])
    }

    var count: Int { notes.count + albums.count + people.count }

    static func isInOrder(_ one: Photo, _ other: Photo) -> Bool { (one.sortDate, one.id) > (other.sortDate, other.id) }

    // MARK: One photo

    func has(_ photo: String) -> Bool { notes[photo] != nil }

    /// Whether it's there and not in Recently Deleted.
    func isLiving(_ photo: String) -> Bool { notes[photo].map { !$0.flags.contains(.isTrashed) } ?? false }

    func entry(_ photo: String) -> PhotoEntry? { has(photo) ? index.entry(photo) : nil }

    /// As the screens show it.
    func photo(_ id: String) -> Photo? {
        catchUp()
        return notes[id].flatMap { place(of: id, $0.date) }.map { list[$0] }
    }

    private func place(of id: String, _ date: Date) -> Int? {
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if (list[middle].sortDate, list[middle].id) > (date, id) { low = middle + 1 } else { high = middle }
        }
        return low < list.count && list[low].id == id ? low : nil
    }

    // MARK: What the documents say

    /// Takes over what a photo's document says now.
    /// - Returns: the entry it had, or nil when that's the same.
    @discardableResult
    func note(_ entry: PhotoEntry?, of id: String, coded: Data? = nil) throws -> (old: PhotoEntry?, isNew: Bool) {
        guard let entry else {
            guard let known = notes[id] else { return (nil, false) }
            let old = index.entry(id)
            gone[id] = gone[id] ?? known.date
            index.delete(id)
            (notes[id], reviews[id]) = (nil, nil)
            changed.insert(id)
            return (old, true)
        }
        let coded = try coded ?? CompactCoding.encode(entry), note = PhotoNote(entry, coded: coded), known = notes[id]
        guard known?.digest != note.digest else { return (nil, false) }
        let old = known == nil ? nil : index.entry(id)
        index.write(entry, coded: coded, old: old)
        notes[id] = note
        // Until it's worked out again, it's where it was.
        if let date = known?.date ?? gone[id] { notes[id]?.date = date }
        noteDevices(entry)
        changed.insert(id)
        return (old, true)
    }

    func note(_ entry: AlbumEntry?, of id: String) {
        guard entry != albums[id] else { return }
        albums[id] = entry
        index.write(.album, id, entry)
        note(entry?.comeback?.by, entry?.comeback?.change)
    }

    /// - Returns: whether it's new.
    func note(_ entry: PersonEntry?, of id: String) -> Bool {
        guard entry != people[id] else { return false }
        people[id] = entry
        index.write(.person, id, entry)
        entry?.contest?.writers.values.forEach { note($0) }
        return true
    }

    /// - Returns: whether it's new.
    func note(_ entry: LibraryEntry) -> Bool {
        guard entry != library else { return false }
        library = entry
        index.write(.library, entry)
        return true
    }

    /// - Returns: whether they're new.
    func note(_ prints: FacePrints?, of id: String) -> Bool {
        guard prints != index.prints(id) else { return false }
        index.write(prints, id)
        return true
    }

    private func noteDevices(_ entry: PhotoEntry) {
        entry.editors.values.forEach { note($0) }
        entry.contests.values.forEach { $0.writers.values.forEach { note($0) } }
        note(entry.comeback?.by, entry.comeback?.change)
    }

    private func note(_ writers: Writer?...) { for case let device? in writers.map({ $0?.device }) { devices.insert(device) } }

    /// The devices whose names matter now and may not be known yet.
    func devicesToName() -> Set<String> {
        defer { devices = [] }
        return devices.union(nameless.keys)
    }

    // MARK: The state

    typealias Names = [String: (name: String, kind: Device.Kind)]

    /// What a photo looks like depends on this, besides on its own document.
    private struct Context: Sendable {
        var roots: [String: String] = [:]
        var guesses: [FaceRef: String] = [:]
        var library = LibraryEntry()
        var names: Names = [:]

        init() {}
        init(_ catalog: Catalog, names: Names) {
            roots = Dictionary(uniqueKeysWithValues: catalog.people.keys.map { ($0, catalog.root($0)) })
            (guesses, library, self.names) = (catalog.sorted.guesses, catalog.library, names)
        }

        func author(_ writer: Writer) -> Author {
            let known = writer.device.flatMap { names[$0] }
            return Author(device: known?.name ?? "Another device", deviceKind: known?.kind ?? .mac, date: writer.date)
        }
    }

    /// The state for the screens, after everything that was noted since the last
    /// time, and whether photos changed in it. It also writes all of that down.
    func state(names: Names) -> (state: LibraryState, hasNewPhotos: Bool) {
        let context = Context(self, names: names)
        noteChanges(from: self.context, to: context)
        self.context = context
        catchUp()
        defer { hasNewPhotos = false }
        let roots = context.roots
        var state = LibraryState()
        state.photos = list
        state.albums = albums.values.map { entry in
            var album = entry.album
            album.parent = parent(of: album.id)
            album.photos = album.photos.filter(isLiving)
            if let cover = album.cover, !album.photos.contains(cover) { album.cover = nil }
            return album
        }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        let living = people.values.filter { roots[$0.person.id] == $0.person.id }
        state.people = living.map { entry in
            var person = entry.person
            if let cover = person.cover.flatMap(photo), cover.trashed == nil, cover.people.contains(person.id) { return person }
            person.cover = nil
            return person
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        state.hiddenMemories = library.hiddenMemories
        state.reviews = (reviews.values.flatMap(\.self) + reviews(living, author: context.author)).sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        state.faceGroups = groups ?? faceGroups(roots)
        groups = state.faceGroups
        state.similar = similarGroups()
        index.commit()
        return (state, hasNewPhotos)
    }

    /// Finds the photos that look another way now although their documents are
    /// the same.
    private func noteChanges(from old: Context, to new: Context) {
        if (old.library.findsTags, old.library.tagRound, old.library.faceRound) != (new.library.findsTags, new.library.tagRound, new.library.faceRound) {
            changed.formUnion(notes.keys)
            groups = nil
        }
        let people = Set(old.roots.keys).union(new.roots.keys).filter { old.roots[$0] != new.roots[$0] }
        if !people.isEmpty {
            for (id, note) in notes where note.people.contains(where: people.contains) { changed.insert(id) }
            groups = nil
        }
        if !people.isEmpty || old.guesses != new.guesses {
            for (face, person) in new.guesses where old.guesses[face] != person || people.contains(person) { changed.insert(face.photo) }
            for face in old.guesses.keys where new.guesses[face] == nil { changed.insert(face.photo) }
        }
        for (device, photos) in nameless where new.names[device] != nil {
            changed.formUnion(photos)
            nameless[device] = nil
        }
    }

    private struct Shown: Sendable {
        var photo: Photo
        var reviews: [Review]
        /// Devices without a name.
        var nameless: [String]
        var data: Data
    }

    /// Works out the photos that changed. Between two states, it goes by what is
    /// known from the last one.
    private func catchUp() {
        guard !changed.isEmpty else { return }
        let ids = changed, context = context
        changed = []
        var coded: [(note: PhotoNote, data: Data)] = []
        for id in ids { if let note = notes[id], let data = index.coded(id) { coded.append((note, data)) } }
        let shown = (try? coded.inParallel { one -> Shown in
            try Self.show(CompactCoding.decode(PhotoEntry.self, from: one.data), one.note, context)
        }) ?? []
        var new: [Photo] = [], left: Set<Int> = [], places: [(place: Int, photo: Photo)] = []
        for one in shown {
            let photo = one.photo, id = photo.id
            for device in one.nameless { nameless[device, default: []].insert(id) }
            reviews[id] = one.reviews.isEmpty ? nil : one.reviews
            index.write(shown: id, one.data)
            let place = notes[id].flatMap { self.place(of: id, $0.date) }
            notes[id]?.date = photo.sortDate
            guard let place else {
                new.append(photo)
                continue
            }
            let old = list[place]
            guard old != photo else { continue }
            if old.faces != photo.faces || old.trashed != photo.trashed { groups = nil }
            if old.sortDate == photo.sortDate { places.append((place, photo)) } else {
                left.insert(place)
                new.append(photo)
            }
        }
        for (id, date) in gone where !has(id) { if let place = place(of: id, date) { left.insert(place) } }
        gone = [:]
        for (place, photo) in places { list[place] = photo }
        if !places.isEmpty { hasNewPhotos = true }
        guard !new.isEmpty || !left.isEmpty else { return }
        groups = nil
        list = Self.merged(list, without: left, new.sorted(by: Self.isInOrder))
        hasNewPhotos = true
    }

    private static func merged(_ photos: [Photo], without left: Set<Int>, _ new: [Photo]) -> [Photo] {
        var result: [Photo] = [], next = 0
        result.reserveCapacity(photos.count + new.count)
        for (place, photo) in photos.enumerated() where !left.contains(place) {
            while next < new.count, isInOrder(new[next], photo) {
                result.append(new[next])
                next += 1
            }
            result.append(photo)
        }
        return result + new[next...]
    }

    /// What the screens show of a photo.
    private static func show(_ entry: PhotoEntry, _ note: PhotoNote, _ context: Context) throws -> Shown {
        let (roots, library) = (context.roots, context.library)
        var photo = entry.photo
        photo.faces = entry.people.shown { roots[$0] }
        var known = entry.people.all { roots[$0] }
        addGuesses(to: &photo.faces, of: entry, &known, context)
        photo.people = known.sorted()
        if !library.findsTags || library.isOutdated(entry.tagRound) {
            photo.tags.removeAll(where: photo.foundTags.contains)
            photo.foundTags = []
        }
        for index in photo.edits.indices { if let writer = entry.editors[photo.edits[index].id] { photo.edits[index].author = context.author(writer) } }
        let contests = entry.contests.values.flatMap(\.writers.values)
        let writers = Array(entry.editors.values) + contests + [entry.comeback?.by, entry.comeback?.change].compactMap(\.self)
        var note = note
        note.date = photo.sortDate
        return try Shown(photo: photo, reviews: reviews(entry, author: context.author), nameless: writers.compactMap(\.device).filter { context.names[$0] == nil },
                         data: CatalogIndex.code(photo, note))
    }

    /// The groups with a photo that the person hasn't chosen from, without the
    /// photos that went since they were found.
    private func similarGroups() -> [SimilarGroup] {
        similar.reversed().compactMap { group in
            let here = group.filter { notes[$0].map { $0.flags.isDisjoint(with: [.isTrashed, .isHidden]) } ?? false }
            let isOpen = here.contains { notes[$0]?.flags.contains(.isChosen) == false }
            return here.count > 1 && isOpen ? SimilarGroup(photos: here) : nil
        }
    }

    // MARK: Faces

    /// The app's names for faces that have none. They may be older than the
    /// photo's last change, so what the person says is checked again.
    private static func addGuesses(to faces: inout [Face], of entry: PhotoEntry, _ people: inout Set<String>, _ context: Context) {
        let (roots, library) = (context.roots, context.library)
        // Turned off, or from before a reset, a box around nobody in particular
        // helps nobody.
        if let round = library.faceRound, round.isEmpty || entry.faced?.hasSuffix("/" + round) == false {
            let found = Set(entry.people.faces.filter { $0.by == Mark.auto }.map { $0.ids[0] })
            faces.removeAll { $0.person == nil && found.contains($0.id) }
        }
        guard !(library.faceRound ?? "").isEmpty, !context.guesses.isEmpty else { return }
        for index in faces.indices where faces[index].person == nil {
            guard let guess = context.guesses[FaceRef(photo: entry.photo.id, face: faces[index].id)].flatMap({ roots[$0] }),
                  entry.people.marks(faces[index].id)?.refused.contains(where: { roots[$0] == guess }) == false else { continue }
            faces[index].person = guess
            faces[index].isGuess = true
            people.insert(guess)
        }
    }

    /// The groups without the faces that got a name or went since.
    private func faceGroups(_ roots: [String: String]) -> [FaceGroup] {
        guard !(library.faceRound ?? "").isEmpty else { return [] }
        return sorted.groups.compactMap { group in
            var group = group
            group.faces.removeAll { ref in
                guard isLiving(ref.photo), let face = photo(ref.photo)?.faces.first(where: { $0.id == ref.face }) else { return true }
                return face.person != nil && !face.isGuess
            }
            group.likely = group.likely.flatMap { roots[$0] }
            return group.faces.count >= FaceSorter.Limit.group ? group : nil
        }
    }

    /// The person that one became part of, or itself. When two devices merged
    /// two people into each other, the one with the lower ID stays.
    func root(_ id: String) -> String {
        var path = [id]
        while let next = people[path[path.count - 1]]?.merged, people[next] != nil {
            if let start = path.firstIndex(of: next) { return path[start...].min() ?? id }
            path.append(next)
        }
        return path[path.count - 1]
    }

    /// The folder an album is in. When two devices moved two folders into each
    /// other, the one with the lower ID goes to the top, so neither is lost.
    func parent(of id: String) -> String? {
        func next(_ id: String) -> String? {
            guard let parent = albums[id]?.album.parent, albums[parent]?.album.kind == .folder else { return nil }
            return parent
        }
        guard let parent = next(id) else { return nil }
        var path = [id], current = parent
        while true {
            if let start = path.firstIndex(of: current) { return start == 0 && path.min() == id ? nil : parent }
            path.append(current)
            guard let up = next(current) else { return parent }
            current = up
        }
    }

    // MARK: Questions

    private static func reviews(_ entry: PhotoEntry, author: (Writer) -> Author) -> [Review] {
        var result: [Review] = []
        let id = entry.photo.id
        if let contest = entry.contests["edit"] {
            result.append(Review(id: "edits/" + id, question: .edits(photo: id, options: contest.values, combined: combined(contest.values, entry.photo.edits)),
                                 date: contest.date))
        }
        let details = DetailOptions(taken: options(entry.contests["taken"], author) { CaptureDate(text: $0) },
                                    place: options(entry.contests["place"], author) { Place(text: $0) },
                                    caption: options(entry.contests["caption"], author) { $0 })
        if details != DetailOptions() {
            let date = ["taken", "place", "caption"].compactMap { entry.contests[$0]?.date }.max() ?? .distantPast
            result.append(Review(id: "details/" + id, question: .details(photo: id, details), date: date))
        }
        if let comeback = entry.comeback {
            result.append(Review(id: "deleted/" + id, question: .deleted(photo: id, by: author(comeback.by), change: author(comeback.change), changed: comeback.fields),
                                 date: max(comeback.by.date, comeback.change.date)))
        }
        return result
    }

    private func reviews(_ living: [PersonEntry], author: (Writer) -> Author) -> [Review] {
        var result: [Review] = []
        for (id, entry) in albums {
            guard let comeback = entry.comeback else { continue }
            result.append(Review(id: "album/" + id, question: .deletedAlbum(id, by: author(comeback.by), change: author(comeback.change)),
                                 date: max(comeback.by.date, comeback.change.date)))
        }
        for entry in living {
            let names = Self.options(entry.contest, author) { $0 }
            if !names.isEmpty { result.append(Review(id: "name/" + entry.person.id, question: .personName(person: entry.person.id, options: names), date: entry.contest?.date ?? .distantPast)) }
        }
        let same = Dictionary(grouping: living) { $0.person.name.trimmingCharacters(in: .whitespaces).lowercased() }
        for group in same.values where group.count > 1 {
            let group = group.sorted { $0.person.id < $1.person.id }
            for (index, a) in group.enumerated() {
                for b in group[(index + 1)...] {
                    let pair = LibraryEntry.pair(a.person.id, b.person.id)
                    guard !library.apart.contains(pair) else { continue }
                    result.append(Review(id: "same/" + pair, question: .samePerson(a.person.id, b.person.id),
                                         date: max(a.added?.date ?? .distantPast, b.added?.date ?? .distantPast)))
                }
            }
        }
        return result
    }

    private static func options<Value>(_ contest: Contest?, _ author: (Writer) -> Author, _ read: (String) -> Value?) -> [ReviewOption<Value>] {
        guard let contest else { return [] }
        return contest.values.compactMap { text in
            read(text).map { ReviewOption(id: text, value: $0, author: author(contest.writers[text] ?? Writer(date: .distantPast)), isShown: text == contest.shown) }
        }
    }

    /// The steps of all the edits in one, or nil when they don't go together:
    /// they change the same thing, start from different pictures, or one is a
    /// finished picture or the original.
    static func combined(_ options: [EditID], _ edits: [PhotoEdit]) -> EditSteps? {
        let chosen = options.compactMap { id in edits.first { $0.id == id } }
        guard chosen.count == options.count, let first = chosen.first, var steps = first.steps else { return nil }
        for edit in chosen.dropFirst() {
            guard edit.base == first.base, let next = edit.steps.flatMap({ steps.combined(with: $0) }) else { return nil }
            steps = next
        }
        return steps
    }
}
