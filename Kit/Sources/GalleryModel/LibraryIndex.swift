import Foundation

/// Finds photos by their IDs. It holds only where each is in the list, which
/// takes much less memory than a dictionary of photos.
public struct PhotosByID: Sendable {
    private let photos: [Photo]
    private let places: [EntityID: Int]

    public init(_ photos: [Photo]) {
        self.photos = photos
        var places = [EntityID: Int](minimumCapacity: photos.count)
        // From the end, so that the first of two with one ID stays.
        for index in photos.indices.reversed() { places[photos[index].id] = index }
        self.places = places
    }

    private init(_ photos: [Photo], places: [EntityID: Int]) { (self.photos, self.places) = (photos, places) }

    /// The same for photos that are all in the same places.
    func with(_ photos: [Photo]) -> PhotosByID { PhotosByID(photos, places: places) }

    public subscript(id: EntityID) -> Photo? { places[id].map { photos[$0] } }

    func place(of id: EntityID) -> Int? { places[id] }
}

/// What the screens look up often in a `LibraryState`.
public struct LibraryIndex: Sendable {
    public private(set) var state: LibraryState
    public private(set) var photos: PhotosByID
    public let albums: [EntityID: Album]
    public let people: [EntityID: Person]
    /// What a search finds each person by.
    public let names: [EntityID: String]
    /// The photos that a grid shows, newest first.
    public private(set) var grid: [Photo]
    public private(set) var months: [PhotoMonth]
    /// The years with photos, newest first.
    public let years: [Int]
    /// The people and tags on all of the grid's photos.
    public let choices: SearchChoices
    /// Browsable photos of each person, newest first.
    public private(set) var photosOfPerson: [EntityID: [Photo]]
    /// Browsable photos of all albums in each folder, also of those in folders
    /// in it, newest first. Each photo is there once, and folders without photos
    /// are missing.
    public private(set) var photosOfFolder: [EntityID: [Photo]]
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
        (photos, photosOfFolder, photoCounts, albumsByNewest) = await (
            found.photos, found.ofFolder, found.counts, found.byNewest
        )
    }

    /// Of the library's last state with the person's changes.
    public init(_ changes: WaitingChanges) async { await self.init(changes.state) }

    /// The same after a change to a few photos that leaves each where it is,
    /// such as a new favorite. It takes a moment, also in a large library.
    /// - Returns: nil when more than that changed.
    public func after(_ change: ChangedState) -> LibraryIndex? {
        guard !change.photos.isEmpty, change.photos.count <= 100, change.state.albums == state.albums,
            change.state.people == state.people
        else { return nil }
        for place in change.photos {
            guard change.state.photos[place].isAsBefore(state.photos[place]) else { return nil }
        }
        var new = self
        new.state = change.state
        new.photos = photos.with(change.state.photos)
        for photo in change.photos.map({ change.state.photos[$0] }) where photo.isBrowsable {
            new.grid.replace(photo)
            for index in new.months.indices where new.months[index].photos.replace(photo) { break }
            for person in photo.people { new.photosOfPerson[person]?.replace(photo) }
            for folder in new.photosOfFolder.keys { new.photosOfFolder[folder]?.replace(photo) }
        }
        return new
    }
}

extension Photo {
    /// Whether it's in the same lists and places as an earlier one.
    fileprivate func isAsBefore(_ old: Photo) -> Bool {
        (id, isBrowsable, sortDate, taken) == (old.id, old.isBrowsable, old.sortDate, old.taken)
            && (tags, people, faces) == (old.tags, old.people, old.faces)
    }
}

extension [Photo] {
    /// Puts a photo in the place of the one with its ID. The newest are first.
    /// - Returns: whether it was there.
    @discardableResult
    fileprivate mutating func replace(_ photo: Photo) -> Bool {
        var low = startIndex
        var high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if (self[middle].sortDate, self[middle].id) > (photo.sortDate, photo.id) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low < endIndex, self[low].id == photo.id else { return false }
        self[low] = photo
        return true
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
                if let person = face.person {
                    result.guesses[person, default: []].append(FaceRef(photo: photo.id, face: face.id))
                }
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
            let places = album.photos.compactMap(photos.place)
            let shown = places.filter { state.photos[$0].isBrowsable }
            newest.append((places.min() ?? .max, album))
            result.counts[album.id] = shown.count
            // Two devices can move two folders into each other, so it stops at a circle.
            var seen: Set<EntityID> = []
            var next = album.parent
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
