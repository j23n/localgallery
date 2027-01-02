import Foundation
import GalleryModel

/// What a sample library starts with.
struct SampleContent: Sendable {
    var state: LibraryState
    var pictures: [EntityID: SampleLibrary.Picture] = [:]
    var finished: [EditID: EditSteps] = [:]

    static func picture(named name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "Pictures") else {
            throw LibraryError.notFound
        }
        return try Data(contentsOf: url)
    }

    /// The video of a drawn Live Photo.
    static func video(named name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: "mov", subdirectory: "Pictures") else {
            throw LibraryError.notFound
        }
        return url
    }

    static func empty() -> SampleContent {
        var content = SampleContent(state: LibraryState())
        content.state.faceFinding.isPossible = true
        return content
    }

    /// 28 drawn photos with albums, people, edits, and one review of each kind.
    static func drawn() -> SampleContent {
        var content = SampleContent(state: LibraryState())
        content.addPeople()
        content.addPhotos()
        content.addAlbums()
        content.addEdits()
        content.addReviews()
        content.state.faceFinding = FaceFinding(isOn: true, isPossible: true, look: LookState(done: content.state.photos.count))
        content.state.tagging.look.done = content.state.photos.count
        let bytes = content.state.photos.reduce(0) { $0 + $1.originalBytes }
        content.state.sync = SyncStatus(
            phase: .idle, lastSync: Date().addingTimeInterval(-120), libraryBytes: bytes, localBytes: bytes)
        content.state.sync.storage.freeable = bytes
        content.state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        return content
    }

    /// The numbers are those of a larger library.
    /// - Parameter pause: why it doesn't go on.
    mutating func addLooks(pause: LookPause? = nil) {
        state.faceFinding.look = LookState(done: 1240, ready: 4070, isRunning: pause == nil, pause: pause)
        state.tagging.look = LookState(done: 3480, ready: 1830, isRunning: pause == nil, pause: pause)
    }

    static func id(_ kind: String, _ name: String) -> EntityID { "\(kind):\(name)" }

    static func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, offset: Int = 7200)
        -> Date
    {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offset) ?? .gmt
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: parts) ?? .distantPast
    }

    private mutating func addPeople() {
        state.people = [
            Person(id: "person:lena", name: "Lena", isFeatured: true, cover: "photo:p1", contact: SampleContacts.lena.link, peopleID: SamplePeople.lena.id),
            Person(id: "person:ada", name: "Ada", cover: "photo:p5"),
            Person(id: "person:tom", name: "Tom", cover: "photo:p2"),
            Person(id: "person:mira", name: "Mira", cover: "photo:p3"),
            Person(id: "person:ruth", name: "Ruth", cover: "photo:p4"),
            Person(id: "person:jonas", name: "Jonas", cover: "photo:p6"),
            Person(id: "person:jonas-2", name: "Jonas", cover: "photo:p2"),
        ]
    }

    /// Adds tags as if the app had found them.
    private mutating func find(_ tags: [String], on photo: EntityID) {
        guard let index = state.photos.firstIndex(where: { $0.id == photo }) else { return }
        state.photos[index].tags += tags
        state.photos[index].foundTags = Set(tags)
    }

    private mutating func addPhotos() {
        add("snow", "First snow", Self.day(2026, 12, 5, 9), at: (47.57, 11.42), tags: ["Nature/Snow"])
        change("snow") { $0.isLive = true }
        add("coffee", "", Self.day(2026, 12, 12, 10), tags: ["Food/Coffee"], favorite: true)
        add("city", "", Self.day(2026, 11, 21, 17), at: (50.11, 8.68), tags: ["Places/Frankfurt"])
        add("plant", "", Self.day(2026, 12, 2, 11), tags: ["Home"])
        add("oranges", "", Self.day(2026, 12, 9, 13), tags: ["Food/Fruit"])
        add("stars", "", Self.day(2026, 12, 13, 22), tags: ["Nature/Night"])
        add("moon", "", Self.day(2026, 12, 14, 23), at: (54.91, 8.31), tags: ["Nature/Night"])
        add(
            "lake", "The jetty before breakfast", Self.day(2026, 10, 11, 8), at: (47.4565, 10.9919),
            tags: ["Nature/Lake"])
        find(["Nature/Mountain", "Places/Pier"], on: "photo:lake")
        add("lakepink", "", Self.day(2026, 10, 10, 18), at: (47.4565, 10.9919), tags: ["Nature/Lake", "Nature/Sunset"])
        add("meadow", "", Self.day(2026, 10, 10, 14), at: (47.46, 11.0), tags: ["Nature/Mountains"])
        add("mist", "", Self.day(2026, 10, 9, 7), at: (47.45, 10.98), tags: ["Nature/Forest"], favorite: true)
        add("autumn", "", Self.day(2026, 10, 18, 15), tags: ["Nature/Forest"])
        add("facades", "", Self.day(2026, 10, 24, 12), at: (55.68, 12.59), tags: ["Places/Copenhagen"])
        add(
            "bridge", "", Self.day(2026, 10, 3, 9, offset: -25_200), at: (37.82, -122.48), offset: -25_200,
            tags: ["Places/San Francisco"])
        add(
            "balloons", "", Self.day(2026, 9, 12, 7, offset: 10_800), at: (38.64, 34.83), offset: 10_800,
            tags: ["Places/Cappadocia"])
        add("tulips", "", Self.day(2026, 4, 19, 13), tags: ["Nature/Flowers"])
        add("sunset", "", Self.day(2026, 8, 14, 21), at: (54.91, 8.31), tags: ["Nature/Sunset"])
        add("lighthouse", "", Self.day(2026, 8, 12, 16), at: (54.95, 8.34), tags: ["Places/Sylt"])
        add("wheat", "", Self.day(2026, 7, 26, 18), tags: ["Nature/Fields"])
        add("lavender", "", Self.day(2026, 7, 4, 20), at: (43.93, 5.45), tags: ["Nature/Flowers"])
        add("aerial", "", Self.day(2026, 8, 13, 11), at: (54.9, 8.3), tags: ["Nature/Beach"])
        add("sail", "", Self.day(1999, 8, 12, 15), at: (54.91, 8.31), tags: ["Family"])
        add("p1", "", Self.day(2026, 10, 11, 10), people: ["lena"])
        add("p2", "", Self.day(2026, 8, 13, 17), people: ["tom", "jonas-2"])
        add("p3", "", Self.day(2026, 7, 25, 16), people: ["mira"])
        add("p4", "", Self.day(2026, 6, 6, 12), people: ["ruth"])
        add("p5", "", Self.day(2026, 5, 23, 12), people: ["ada"])
        add("p6", "", Self.day(2026, 8, 12, 13), people: ["jonas"])
    }

    private mutating func add(
        _ picture: String, _ caption: String, _ date: Date, at place: (Double, Double)? = nil, offset: Int = 7200,
        tags: [String] = [], people: [String] = [], favorite: Bool = false
    ) {
        let number = 4821 - state.photos.count
        let id = Self.id("photo", picture)
        let square = people.isEmpty ? 560 : 400
        let size = picture == "lake" ? (1440, 1080) : (square, square)
        pictures[id] = .drawn(picture)
        state.photos.append(
            Photo(
                id: id, name: "IMG_\(number).JPG", width: size.0, height: size.1, camera: "iPhone 17 Pro",
                originalBytes: Int64(18 + number * 7 % 41) * 100_000, added: date, taken: CaptureDate(date: date, offset: offset),
                place: place.map { Place(latitude: $0.0, longitude: $0.1) }, caption: caption, isFavorite: favorite,
                tags: tags, people: people.map { Self.id("person", $0) },
                // The drawn people all look out of the same place.
                faces: people.prefix(1).map {
                    Face(
                        id: "face", area: FaceArea(x: 0.3, y: 0.24, width: 0.4, height: 0.46),
                        person: Self.id("person", $0))
                }))
    }

    /// Adds photos as if the app had found faces on them: more of Lena, whom it
    /// knows, some that may be Mira, and a stranger.
    mutating func addFaces() {
        func more(of picture: String, _ count: Int, person: EntityID? = nil) -> [FaceRef] {
            guard let first = state.photos.first(where: { $0.id == Self.id("photo", picture) }) else { return [] }
            return (1...count).map { number in
                let date = first.sortDate.addingTimeInterval(Double(number) * -90_000)
                let photo = Photo(
                    id: "\(first.id)-\(number)", name: "IMG_\(4821 - state.photos.count).JPG", width: first.width,
                    height: first.height, camera: first.camera, originalBytes: first.originalBytes, added: date,
                    taken: CaptureDate(date: date, offset: 7200), people: person.map { [$0] } ?? [],
                    faces: first.faces.map { Face(id: $0.id, area: $0.area, person: person, isGuess: person != nil) })
                pictures[photo.id] = .drawn(picture)
                state.photos.append(photo)
                return FaceRef(photo: photo.id, face: "face")
            }
        }
        _ = more(of: "p1", 5, person: "person:lena")
        let strangers = more(of: "p4", 7)
        let mira = more(of: "p3", 4)
        state.faceGroups = [
            FaceGroup(id: strangers[0], faces: strangers),
            FaceGroup(id: mira[0], faces: mira, likely: "person:mira"),
        ]
        state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
    }

    /// Adds photos as if some things had been taken several times in a row. After
    /// four different groups, the first photo repeats, on a day of its own each time.
    mutating func addSimilar(_ groups: Int) {
        let drawn = [("snow", 5), ("mist", 23), ("lighthouse", 8), ("p2", 11)]
        state.similar = (0..<groups).compactMap { group in
            let (picture, count) = group < drawn.count ? drawn[group] : ("snow", 2 + group % 9)
            guard var first = state.photos.first(where: { $0.id == Self.id("photo", picture) }) else { return nil }
            if group >= drawn.count {
                let date = first.sortDate.addingTimeInterval(Double(drawn.count - group) * 86_400)
                first = first.copy(id: "\(first.id)-group-\(group)")
                first.taken = CaptureDate(date: date, offset: first.taken?.offset ?? 0)
                first.added = date
                pictures[first.id] = .shot(picture, EditSteps())
                state.photos.append(first)
            }
            let more = (1...count).map { number -> EntityID in
                let date = first.sortDate.addingTimeInterval(Double(number) * 3)
                var photo = first.copy(id: "\(first.id)-\(number)")
                photo.name = "IMG_\(4821 - state.photos.count).JPG"
                photo.taken = CaptureDate(date: date, offset: first.taken?.offset ?? 0)
                photo.added = date
                photo.faces = []
                photo.isFavorite = false
                // Each from a slightly different place and in other light.
                let shift = Double(number * 7 % 11) / 100, other = Double(number * 5 % 9) / 100
                pictures[photo.id] = .shot(picture, EditSteps(
                    crop: .init(x: shift, y: other, width: 0.86, height: 0.86), light: .init(exposure: (other - 0.04) * 3)))
                state.photos.append(photo)
                return photo.id
            }
            return SimilarGroup(photos: [first.id] + more)
        }
        state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        let places = Dictionary(uniqueKeysWithValues: zip(state.photos.map(\.id), state.photos.indices))
        state.similar.sort { places[$0.id] ?? 0 < places[$1.id] ?? 0 }
    }

    /// Adds photos from cameras without GPS: next to photos from a phone, in an
    /// album called like a town, with a town in their files' names, and some that
    /// nothing is known about.
    mutating func addMissingPlaces() {
        func add(_ kind: String, _ drawn: [String], _ count: Int, camera: String, from first: Date, every hours: Double, name: (Int) -> String) -> [EntityID] {
            (0..<count).map { number in
                let picture = drawn[number % drawn.count], date = first.addingTimeInterval((Double(number) * hours * 3600).rounded())
                let photo = Photo(
                    id: "photo:\(kind)-\(number)", name: name(number), width: 560, height: 560, camera: camera, originalBytes: 2_400_000, added: date,
                    taken: CaptureDate(date: date, offset: 0))
                let shift = Double(number * 7 % 11) / 100, other = Double(number * 5 % 9) / 100
                pictures[photo.id] = .shot(picture, EditSteps(crop: .init(x: shift, y: other, width: 0.86, height: 0.86), light: .init(exposure: (other - 0.04) * 3)))
                state.photos.append(photo)
                return photo.id
            }
        }
        func number(_ start: Int, _ prefix: String) -> (Int) -> String { { "\(prefix)\(start + $0).JPG" } }
        func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date { Self.day(year, month, day, hour, offset: 0) }
        _ = add("lakeside", ["mist", "lakepink", "autumn"], 12, camera: "Canon EOS 80D", from: day(2026, 10, 10, 15), every: 0.2, name: number(3301, "IMG_"))
        _ = add("harbor", ["facades", "sail", "coffee"], 9, camera: "Canon EOS 80D", from: day(2026, 10, 24, 15), every: 0.3, name: number(3402, "IMG_"))
        let hamburg = add("hamburg", ["sail", "facades", "coffee", "sunset", "moon"], 86, camera: "Canon EOS 400D", from: day(2007, 5, 12, 9), every: 2.3, name: number(1204, "IMG_"))
        _ = add("copenhagen", ["facades", "bridge", "plant"], 34, camera: "Canon PowerShot G1", from: day(2005, 7, 20, 10), every: 1.7) {
            "Kopenhagen \(String($0 + 1001).dropFirst()).jpg"
        }
        _ = add("garden", ["tulips", "plant", "oranges", "wheat"], 41, camera: "NIKON D70", from: day(2004, 6, 5, 11), every: 3.1, name: number(217, "DSC_0"))
        _ = add("winter", ["snow", "stars"], 7, camera: "NIKON D70", from: day(2004, 12, 26, 11), every: 0.6, name: number(633, "DSC_0"))
        addCameraBesidePhone()
        state.albums.append(Album(id: "album:hamburg", name: "Hamburg 2007", order: "d", photos: hamburg))
        state.photos.sort { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
    }

    /// Adds a day with a phone and a camera. The camera's clock is two hours behind.
    private mutating func addCameraBesidePhone() {
        func add(_ kind: String, _ camera: String, _ shots: [(picture: String, hour: Int, minute: Int)], offset: Int, at place: (Int) -> Place?) {
            for (number, shot) in shots.enumerated() {
                let date = Self.day(2019, 10, 10, shot.hour, offset: offset).addingTimeInterval(Double(shot.minute) * 60)
                let photo = Photo(
                    id: "photo:\(kind)-\(number)", name: "\(kind.uppercased())\(4101 + number).JPG", width: 560, height: 560, camera: camera, originalBytes: 2_400_000, added: date,
                    taken: CaptureDate(date: date, offset: offset), place: place(shot.hour))
                let shift = Double(number * 7 % 11) / 100
                pictures[photo.id] = .shot(shot.picture, EditSteps(crop: .init(x: shift, y: 0.1 - shift, width: 0.86, height: 0.86)))
                state.photos.append(photo)
            }
        }
        let grainau = Place(latitude: 47.4755, longitude: 11.0235), garmisch = Place(latitude: 47.4917, longitude: 11.0955)
        add("phone", "iPhone XS", [("mist", 9, 10), ("lake", 9, 24), ("lakepink", 10, 48), ("meadow", 11, 5), ("wheat", 12, 38), ("facades", 15, 6), ("autumn", 16, 18)], offset: 7200) {
            $0 < 14 ? grainau : garmisch
        }
        add("dscf", "FUJIFILM X-T3", [
            ("mist", 7, 12), ("mist", 7, 16), ("lake", 7, 21), ("lakepink", 8, 48), ("lake", 8, 53), ("lakepink", 8, 57), ("lake", 9, 2), ("meadow", 10, 35), ("wheat", 10, 41),
            ("facades", 13, 4), ("facades", 13, 9), ("coffee", 13, 16), ("autumn", 14, 22), ("autumn", 14, 30), ("facades", 14, 41), ("coffee", 14, 52),
        ], offset: 0) { _ in nil }
    }

    private mutating func addAlbums() {
        func photos(_ names: String...) -> [EntityID] { names.map { Self.id("photo", $0) } }
        state.albums = [
            Album(id: "album:trips", name: "Trips", kind: .folder, order: "a"),
            Album(
                id: "album:eibsee", name: "Eibsee", parent: "album:trips", order: "a", cover: "photo:lakepink",
                photos: photos("lake", "lakepink", "meadow", "mist", "p1")),
            Album(id: "album:coast", name: "By the sea", kind: .folder, parent: "album:trips", order: "b"),
            Album(
                id: "album:north-sea", name: "North Sea", parent: "album:coast", order: "a", cover: "photo:lighthouse",
                photos: photos("lighthouse", "aerial", "sunset", "p6", "p2", "moon")),
            Album(id: "album:family", name: "Family", kind: .folder, order: "b"),
            Album(
                id: "album:slides", name: "Ruth’s slides", parent: "album:family", order: "a", cover: "photo:sail",
                photos: photos("sail", "p4")),
            Album(
                id: "album:walks", name: "Autumn walks", order: "c", cover: "photo:autumn",
                photos: photos("autumn", "mist", "wheat")),
        ]
    }

    private static let phone = "iPhone"
    private static let mac = "MacBook Air"

    private mutating func addEdits() {
        let mono = EditSteps(light: .init(contrast: 0.25), mono: .init())
        let warm = EditSteps(
            crop: .init(x: 0.12, y: 0, width: 0.72, height: 0.72), color: .init(warmth: 0.35, saturation: 0.2))
        change("lake") {
            $0.edits = [
                PhotoEdit(id: "lake-warm", steps: warm, author: Self.author(Self.mac, .mac, 2026, 10, 17, 21, 8)),
                PhotoEdit(id: "lake-mono", steps: mono, author: Self.author(Self.phone, .phone, 2026, 10, 18, 8, 15)),
            ]
            $0.shownEdit = "lake-mono"
        }
        finished["lavender-photos"] = EditSteps(color: .init(warmth: 0.3, saturation: 0.35))
        change("lavender") {
            $0.edits = [
                PhotoEdit(
                    id: "lavender-photos", steps: nil, author: Self.author("Apple Photos", .mac, 2026, 7, 5, 9, 30)),
                PhotoEdit(
                    id: "lavender-mono", steps: EditSteps(mono: .init()),
                    author: Self.author(Self.phone, .phone, 2026, 12, 20, 19, 2)),
            ]
            $0.shownEdit = "lavender-photos"
        }
        change("balloons") {
            $0.edits = [
                PhotoEdit(
                    id: "balloons-light",
                    steps: EditSteps(light: .init(exposure: 0.15), color: .init(warmth: 0.25)),
                    author: Self.author(Self.mac, .mac, 2026, 12, 17, 20, 5))
            ]
            $0.shownEdit = "balloons-light"
        }
    }

    private mutating func change(_ picture: String, _ change: (inout Photo) -> Void) {
        guard let index = state.photos.firstIndex(where: { $0.id == Self.id("photo", picture) }) else { return }
        change(&state.photos[index])
    }

    private static func author(
        _ device: String, _ kind: Device.Kind, _ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int
    ) -> Author {
        Author(device: device, deviceKind: kind, date: Self.day(year, month, day, hour, minute))
    }

    private mutating func addReviews() {
        let lake = state.photos.first { $0.id == "photo:lake" }
        let steps = lake?.edits.compactMap(\.steps) ?? []
        let combined = steps.count == 2 ? steps[0].combined(with: steps[1]) : nil
        let thursday = Self.author(Self.phone, .phone, 2026, 12, 17, 18, 40)
        let friday = Self.author(Self.mac, .mac, 2026, 12, 18, 20, 21)
        let details = DetailOptions(
            taken: [
                ReviewOption(
                    id: "taken-1", value: CaptureDate(date: Self.day(1999, 8, 12, 15), offset: 7200), author: friday,
                    isShown: true),
                ReviewOption(
                    id: "taken-2", value: CaptureDate(date: Self.day(1998, 7, 1), offset: 7200), author: thursday,
                    isShown: false),
            ],
            place: [
                ReviewOption(
                    id: "place-1", value: Place(latitude: 54.91, longitude: 8.31), author: friday, isShown: true),
                ReviewOption(
                    id: "place-2", value: Place(latitude: 54.68, longitude: 8.55), author: thursday, isShown: false),
            ])
        state.reviews = [
            Review(
                id: "review-lake",
                question: .edits(photo: "photo:lake", options: ["lake-mono", "lake-warm"], combined: combined),
                date: Self.day(2026, 10, 18, 8, 15)),
            Review(id: "review-sail", question: .details(photo: "photo:sail", details), date: friday.date),
            Review(
                id: "review-balloons",
                question: .deleted(photo: "photo:balloons", by: thursday, change: friday, changed: [.edit]),
                date: friday.date),
            Review(
                id: "review-lavender",
                question: .edits(
                    photo: "photo:lavender", options: ["lavender-photos", "lavender-mono"], combined: nil),
                date: Self.day(2026, 12, 20, 19, 2)),
            Review(
                id: "review-mira",
                question: .personName(
                    person: "person:mira",
                    options: [
                        ReviewOption(id: "name-1", value: "Mira", author: thursday, isShown: true),
                        ReviewOption(id: "name-2", value: "Mirabel", author: friday, isShown: false),
                    ]),
                date: friday.date),
            Review(
                id: "review-jonas", question: .samePerson("person:jonas", "person:jonas-2"), date: thursday.date),
            Review(
                id: "review-walks", question: .deletedAlbum("album:walks", by: thursday, change: friday),
                date: friday.date),
        ]
        state.merged = [
            MergeNote(
                id: "merged-1", what: .addedToAlbum(name: "Eibsee", photos: 3), devices: [Self.phone, Self.mac],
                date: friday.date),
            MergeNote(id: "merged-2", what: .tags(photos: 12), devices: [Self.phone, "iPad"], date: thursday.date),
            MergeNote(id: "merged-3", what: .favorites(photos: 2), devices: ["iPad"], date: thursday.date),
        ]
    }
}
