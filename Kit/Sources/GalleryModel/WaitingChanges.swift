import Foundation

/// The person's changes that the library hasn't written down yet, on top of
/// its last state. So the screens show a change at once.
public struct WaitingChanges: Sendable {
    private struct Change: Sendable {
        var id: UUID
        var change: LibraryChange
        var date: Date
        /// Whether the library has made it. Its next state has it.
        var isDone = false
    }

    private var last: LibraryState
    private var changes: [Change] = []

    public init(_ state: LibraryState = LibraryState()) { last = state }

    /// The library's last state with the changes that it may lack.
    public var state: LibraryState { changes.reduce(last) { $0.after($1.change, at: $1.date)?.state ?? $0 } }

    /// Takes the library's next state.
    public mutating func receive(_ state: LibraryState) {
        changes.removeAll(where: \.isDone)
        last = state
    }

    /// The person made a change. The library gets it now.
    public mutating func begin(_ change: LibraryChange, at date: Date) -> UUID {
        let new = Change(id: UUID(), change: change, date: date)
        changes.append(new)
        return new.id
    }

    /// The library has made the change. It stays until the next state, which may
    /// still be on its way.
    public mutating func finish(_ id: UUID) {
        guard let index = changes.firstIndex(where: { $0.id == id }) else { return }
        changes[index].isDone = true
    }

    /// The library couldn't make the change.
    public mutating func drop(_ id: UUID) { changes.removeAll { $0.id == id } }
}

/// A state after a change.
public struct ChangedState: Sendable {
    public var state: LibraryState
    /// The places of the photos in the state that the change is about.
    public var photos: [Int]
}

extension LibraryState {
    /// What the person expects to see after a change. The library's own state
    /// comes later, and it may know more, such as where a photo from Recently
    /// Deleted goes in its albums. To make a change twice is the same as once.
    /// - Returns: nil when the change waits for the library, because only it can
    ///   tell.
    public func after(_ change: LibraryChange, at now: Date) -> ChangedState? {
        var new = ChangedState(state: self, photos: [])
        switch change {
        case .setFavorite(let ids, let on): new.edit(ids) { $0.isFavorite = on }
        case .setHidden(let ids, let on):
            new.edit(ids) { $0.isHidden = on }
            if on { new.state.leaveSimilar(Set(ids)) }
        case .addTag(let ids, let tag):
            new.edit(ids) { photo in
                if !photo.tags.contains(tag) { photo.tags = (photo.tags + [tag]).sorted() }
                photo.foundTags.remove(tag)
            }
        case .removeTag(let ids, let tag):
            new.edit(ids) { photo in
                photo.tags.removeAll { $0 == tag }
                photo.foundTags.remove(tag)
            }
        case .setTaken(let id, let date):
            new.edit([id]) { $0.taken = date }
            new.state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        case .setTimes(let dates):
            new.edit(Array(dates.keys)) { $0.taken = dates[$0.id] }
            new.state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        case .setPlace(let ids, let place):
            new.edit(ids) { ($0.place, $0.placeOrigin) = (place, place == nil ? .removed : .person) }
        case .setPlaces(let places): new.edit(Array(places.keys)) { ($0.place, $0.placeOrigin) = (places[$0.id], .person) }
        case .forgetPlaces(let ids): new.edit(ids) { ($0.place, $0.placeOrigin) = (nil, .file) }
        case .setCaption(let id, let caption): new.edit([id]) { $0.caption = caption }
        case .showEdit(let id, let edit):
            new.edit([id]) { photo in
                if edit == nil || photo.edits.contains(where: { $0.id == edit }) { photo.shownEdit = edit }
            }

        case .trash(let ids): new.trash(ids, now)
        case .chooseSimilar(let keep, let trash):
            new.trash(trash.filter { !keep.contains($0) }, now)
            new.state.similar.removeAll { $0.photos.allSatisfy(keep.contains) }
        case .restore(let ids): new.edit(ids) { $0.trashed = nil }
        case .erase(let ids):
            let gone = Set(ids)
            new.state.leaveAlbums(gone)
            new.state.leaveSimilar(gone)
            new.state.photos.removeAll { gone.contains($0.id) }

        case .renameAlbum(let id, let name): new.state.editAlbum(id) { $0.name = name }
        case .addToAlbum(let id, let photos):
            let living = Set(self.photos.lazy.filter { $0.trashed == nil }.map(\.id))
            new.state.editAlbum(id) { album in
                album.photos += photos.filter { living.contains($0) && !album.photos.contains($0) }
            }
        case .removeFromAlbum(let id, let photos):
            let gone = Set(photos)
            new.state.editAlbum(id) { $0.leave(gone) }
        case .setAlbumCover(let id, let photo):
            new.state.editAlbum(id) { if $0.photos.contains(photo) { $0.cover = photo } }

        case .renamePerson(let id, let name): new.state.editPerson(id) { $0.name = name }
        case .setPersonHidden(let id, let on): new.state.editPerson(id) { $0.isHidden = on }
        case .setPersonFeatured(let id, let on): new.state.editPerson(id) { $0.isFeatured = on }
        case .setPersonCover(let id, let photo):
            let isThere = photos.contains { $0.id == photo && $0.trashed == nil && $0.people.contains(id) }
            new.state.editPerson(id) { if isThere { $0.cover = photo } }
        case .setPersonContact(let id, let link): new.state.editPerson(id) { $0.contact = link }
        case .setPersonPeopleID(let id, let peopleID): new.state.editPerson(id) { $0.peopleID = peopleID }
        case .setMemoriesHidden(let ids, true): new.state.hiddenMemories.formUnion(ids)
        case .setMemoriesHidden(let ids, false): new.state.hiddenMemories.subtract(ids)

        case .setFindsTags, .resetTags, .saveEdit, .makeAlbum, .moveAlbum, .removeFolder, .deleteAlbum, .addPerson,
            .removePerson, .addFace, .nameFace,
            .unnameFace, .removeFace, .nameFaces, .checkFaces, .removeFaces, .setFindsFaces, .resetFaces, .mergePeople,
            .answer:
            return nil
        }
        return new
    }

    fileprivate mutating func editAlbum(_ id: EntityID, _ change: (inout Album) -> Void) {
        if let index = albums.firstIndex(where: { $0.id == id }) { change(&albums[index]) }
    }

    fileprivate mutating func editPerson(_ id: EntityID, _ change: (inout Person) -> Void) {
        if let index = people.firstIndex(where: { $0.id == id }) { change(&people[index]) }
    }

    fileprivate mutating func leaveAlbums(_ gone: Set<EntityID>) {
        for index in albums.indices { albums[index].leave(gone) }
        for index in people.indices {
            if let cover = people[index].cover, gone.contains(cover) { people[index].cover = nil }
        }
    }

    /// A group is there as long as it has two photos.
    fileprivate mutating func leaveSimilar(_ gone: Set<EntityID>) {
        for index in similar.indices { similar[index].photos.removeAll(where: gone.contains) }
        similar.removeAll { $0.photos.count < 2 }
    }
}

extension Album {
    fileprivate mutating func leave(_ gone: Set<EntityID>) {
        guard photos.contains(where: gone.contains) else { return }
        photos.removeAll(where: gone.contains)
        if let cover, gone.contains(cover) { self.cover = nil }
    }
}

extension ChangedState {
    fileprivate mutating func edit(_ ids: [EntityID], _ change: (inout Photo) -> Void) {
        let ids = Set(ids)
        photos = state.photos.indices.filter { ids.contains(state.photos[$0].id) }
        for index in photos { change(&state.photos[index]) }
    }

    fileprivate mutating func trash(_ ids: [EntityID], _ now: Date) {
        edit(ids) { $0.trashed = $0.trashed ?? now }
        state.leaveAlbums(Set(ids))
        state.leaveSimilar(Set(ids))
    }
}
