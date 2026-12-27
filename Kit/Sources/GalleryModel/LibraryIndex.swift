import Foundation

/// Finds photos by their IDs. It holds only where each is in the list, which
/// takes much less memory than a dictionary of photos.
public struct PhotosByID: Sendable {
    private let photos: [Photo]
    private let places: [EntityID: Int]

    public init(_ photos: [Photo]) {
        self.photos = photos
        var places = Dictionary<EntityID, Int>(minimumCapacity: photos.count)
        // From the end, so that the first of two with one ID stays.
        for index in photos.indices.reversed() { places[photos[index].id] = index }
        self.places = places
    }

    public subscript(id: EntityID) -> Photo? { places[id].map { photos[$0] } }

    func place(of id: EntityID) -> Int? { places[id] }
}

/// What the screens look up often in a `LibraryState`.
public struct LibraryIndex: Sendable {
    public let state: LibraryState
    public let photos: PhotosByID
    public let albums: [EntityID: Album]
    public let people: [EntityID: Person]
    /// What a search finds each person by.
    public let names: [EntityID: String]
    /// The photos that a grid shows, newest first.
    public let grid: [Photo]
    public let months: [PhotoMonth]
    /// The years with photos, newest first.
    public let years: [Int]
    /// The people and tags on all of the grid's photos.
    public let choices: SearchChoices
    /// Browsable photos of each person, newest first.
    public let photosOfPerson: [EntityID: [Photo]]
    /// Browsable photos of all albums in each folder, also of those in folders
    /// in it, newest first. Each photo is there once, and folders without photos
    /// are missing.
    public let photosOfFolder: [EntityID: [Photo]]
    /// How many photos each album or folder shows.
    public let photoCounts: [EntityID: Int]
    /// The albums without the folders, the one with the newest photo first.
    public let albumsByNewest: [Album]
    /// Faces that the app gave each person's name, in the order of the photos.
    public let guessesOfPerson: [EntityID: [FaceRef]]

    /// Of an empty library.
    public init() {
        state = LibraryState()
        photos = PhotosByID([])
        (albums, people, names) = ([:], [:], [:])
        (grid, months, years, choices) = ([], [], [], SearchChoices())
        (photosOfPerson, photosOfFolder, photoCounts, albumsByNewest, guessesOfPerson) = ([:], [:], [:], [], [:])
    }

    /// Works out several parts at the same time, because the app opens with it.
    public init(_ state: LibraryState) async {
        self.state = state
        albums = Dictionary(state.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        people = Dictionary(state.people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        names = people.mapValues { [$0.name, $0.contact?.name].compactMap(\.self).joined(separator: " ") }

        async let found = AlbumPhotos.found(in: state)
        let grid = state.photos.browsable
        async let choices = SearchChoices(of: grid)
        async let faces = PersonPhotos.found(in: grid)
        months = grid.byMonth()
        years = Set(months.map(\.year)).sorted(by: >)
        self.grid = grid
        self.choices = await choices
        (photosOfPerson, guessesOfPerson) = await (faces.photos, faces.guesses)
        (photos, photosOfFolder, photoCounts, albumsByNewest) = await (found.photos, found.ofFolder, found.counts, found.byNewest)
    }
}

private struct PersonPhotos {
    var photos: [EntityID: [Photo]] = [:]
    var guesses: [EntityID: [FaceRef]] = [:]

    static func found(in grid: [Photo]) async -> PersonPhotos {
        var result = PersonPhotos()
        for photo in grid {
            for person in photo.people { result.photos[person, default: []].append(photo) }
            for face in photo.faces where face.isGuess {
                if let person = face.person { result.guesses[person, default: []].append(FaceRef(photo: photo.id, face: face.id)) }
            }
        }
        return result
    }
}

private struct AlbumPhotos {
    var photos: PhotosByID
    var ofFolder: [EntityID: [Photo]] = [:]
    var counts: [EntityID: Int] = [:]
    var byNewest: [Album]

    static func found(in state: LibraryState) async -> AlbumPhotos {
        let photos = PhotosByID(state.photos)
        let parents = Dictionary(state.albums.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var result = AlbumPhotos(photos: photos, byNewest: [])
        var inFolder: [EntityID: Set<Int>] = [:]
        // Where the newest photo is, for each album.
        var newest: [(place: Int, album: Album)] = []
        for album in state.albums where album.kind == .album {
            let places = album.photos.compactMap(photos.place), shown = places.filter { state.photos[$0].isBrowsable }
            newest.append((places.min() ?? .max, album))
            result.counts[album.id] = shown.count
            // Two devices can move two folders into each other, so it stops at a circle.
            var seen: Set<EntityID> = [], next = album.parent
            while let folder = next, seen.insert(folder).inserted {
                inFolder[folder, default: []].formUnion(shown)
                next = parents[folder] ?? nil
            }
        }
        for (folder, places) in inFolder where !places.isEmpty {
            result.ofFolder[folder] = places.sorted().map { state.photos[$0] }
            result.counts[folder] = result.counts[folder] ?? places.count
        }
        result.byNewest = newest.sorted { $0.place < $1.place }.map(\.album)
        return result
    }
}
