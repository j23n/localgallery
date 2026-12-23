import Foundation
import GalleryModel

/// Everything read from the documents, and the state that the screens get
/// from it. It asks nobody, so every device works out the same from the same
/// documents.
struct Catalog: Sendable {
    var photos: [String: PhotoEntry] = [:]
    var albums: [String: AlbumEntry] = [:]
    var people: [String: PersonEntry] = [:]
    var library = LibraryEntry()

    /// - Parameter author: turns a device's ID into the name to show.
    func state(author: (Writer) -> Author) -> LibraryState {
        let roots = Dictionary(uniqueKeysWithValues: people.keys.map { ($0, root($0)) })
        var state = LibraryState()
        state.photos = photos.values.map { entry in
            var photo = entry.photo
            photo.faces = entry.people.shown { roots[$0] }
            photo.people = entry.people.all { roots[$0] }.sorted()
            if !library.findsTags {
                photo.tags.removeAll(where: photo.foundTags.contains)
                photo.foundTags = []
            }
            for index in photo.edits.indices { if let writer = entry.editors[photo.edits[index].id] { photo.edits[index].author = author(writer) } }
            return photo
        }.sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        state.albums = albums.values.map { entry in
            var album = entry.album
            album.parent = parent(of: album.id)
            album.photos = album.photos.filter { photos[$0].map { $0.photo.trashed == nil } ?? false }
            if let cover = album.cover, !album.photos.contains(cover) { album.cover = nil }
            return album
        }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        let living = people.values.filter { roots[$0.person.id] == $0.person.id }
        state.people = living.map { entry in
            var person = entry.person
            if let cover = person.cover.flatMap({ photos[$0] }), cover.photo.trashed == nil, cover.people.all(root: { roots[$0] }).contains(person.id) { return person }
            person.cover = nil
            return person
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        state.hiddenMemories = library.hiddenMemories
        state.reviews = reviews(living, author: author)
        return state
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

    private func reviews(_ living: [PersonEntry], author: (Writer) -> Author) -> [Review] {
        var result: [Review] = []
        for (id, entry) in photos {
            if let contest = entry.contests["edit"] {
                result.append(Review(id: "edits/" + id, question: .edits(photo: id, options: contest.values, combined: Self.combined(contest.values, entry.photo.edits)),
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
        }
        for entry in living {
            let names = options(entry.contest, author) { $0 }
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
        return result.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    private func options<Value>(_ contest: Contest?, _ author: (Writer) -> Author, _ read: (String) -> Value?) -> [ReviewOption<Value>] {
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
