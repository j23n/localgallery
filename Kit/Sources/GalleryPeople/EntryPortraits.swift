import GalleryModel

/// Where to cut the picture of someone in the People app out of a photo.
public struct EntryPortrait: Hashable, Sendable {
    public let photo: EntityID
    public let edit: EditID?
    /// A square around the face, on the version that shows.
    public let area: FaceArea

    /// Nil when nobody said that the person is there, the version doesn't show
    /// the face, or nobody knows where.
    init?(_ person: EntityID, on photo: Photo) {
        guard let face = photo.faces.first(where: { $0.person == person && !$0.isGuess }), let frame = photo.frame,
            let shown = frame.shown(face.area)
        else { return nil }
        self.photo = photo.id
        edit = photo.shownEdit
        area = shown.portrait(aspect: frame.aspect)
    }

    /// Another one for another picture.
    var source: String {
        let place = [area.x, area.y, area.width, area.height].map { String(Int(($0 * 10000).rounded())) }
        return (["portrait", photo, edit ?? ""] + place).joined(separator: " ")
    }
}

/// The pictures that the library has of the people in the People app. Hidden
/// people, hidden and deleted photos, and faces that only the app named give none.
public struct EntryPortraits: Sendable {
    private struct Source: Sendable {
        let person: EntityID
        /// The one that the person using the app chose.
        var cover: Photo?
        /// Newest first.
        var photos: [Photo]
    }

    /// By the ID in People, the one with the most photos first.
    private let sources: [String: [Source]]

    public init(_ state: LibraryState, _ book: PeopleBook) {
        var ids: [EntityID: String] = [:]
        for person in state.people where !person.isHidden { ids[person.id] = book.entry(of: person)?.id }
        let covers = Set(state.people.lazy.filter { ids[$0.id] != nil }.compactMap(\.cover))
        var coverPhotos: [EntityID: Photo] = [:]
        var photos: [EntityID: [Photo]] = [:]
        for photo in state.photos where !photo.isHidden && photo.trashed == nil {
            if covers.contains(photo.id) { coverPhotos[photo.id] = photo }
            guard photo.isBrowsable else { continue }
            for person in Set(photo.people) where ids[person] != nil { photos[person, default: []].append(photo) }
        }
        var sources: [String: [Source]] = [:]
        for person in state.people {
            guard let id = ids[person.id] else { continue }
            let cover = person.cover.flatMap { coverPhotos[$0] }
            sources[id, default: []].append(Source(person: person.id, cover: cover, photos: photos[person.id] ?? []))
        }
        self.sources = sources.mapValues { $0.sorted { ($0.photos.count, $1.person) > ($1.photos.count, $0.person) } }
    }

    /// The picture that this app shows for someone, and whether it was chosen.
    /// Where that one has no face to cut out, it's the next photo that has one.
    public func best(for id: String) -> (portrait: EntryPortrait, isChosen: Bool)? {
        let sources = sources[id] ?? []
        for source in sources {
            if let cover = source.cover.flatMap({ EntryPortrait(source.person, on: $0) }) { return (cover, true) }
        }
        for source in sources {
            for photo in source.photos {
                if let portrait = EntryPortrait(source.person, on: photo) { return (portrait, false) }
            }
        }
        return nil
    }

    /// Whether a picture that was cut out earlier may still be shown.
    func has(for id: String, _ isSame: (EntryPortrait) -> Bool) -> Bool {
        (sources[id] ?? []).contains { source in
            ([source.cover].compactMap(\.self) + source.photos).contains { photo in
                EntryPortrait(source.person, on: photo).map(isSame) ?? false
            }
        }
    }
}
