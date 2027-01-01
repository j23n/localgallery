import Crypto
import Foundation
import GalleryModel

/// The state that the screens showed last, so that the app opens with it at
/// once and the library opens behind it.
///
/// It's in a ``SealedFile``. Nothing is lost without it.
enum KeptState {
    /// Raise it when something is written in another way than before.
    static let format: UInt64 = 2
    private static let kind = "state"
    /// How many photos are in one part of the file. Several parts are sealed
    /// and opened at the same time.
    static let partSize = 5000

    static func file(of library: URL) -> URL { library.deletingLastPathComponent().appendingPathComponent(library.lastPathComponent + ".state") }

    // MARK: Reading

    /// Nil when there's none, or it's of no use anymore.
    static func read(from file: URL, key: SymmetricKey) async -> LibraryState? {
        guard let file = SealedFile(reading: file, kind: kind, key: key), file.count > 0 else { return nil }
        return try? await open(file)
    }

    private static func open(_ file: SealedFile) async throws -> LibraryState {
        let parts = try await withThrowingTaskGroup(of: (Int, [Photo]).self) { group in
            for index in 1..<file.count { group.addTask { (index, try read(file.part(index)) { try $0.list { try $0.photo() } }) } }
            return try await group.reduce(into: [Int: [Photo]]()) { $0[$1.0] = $1.1 }
        }
        var photos: [Photo] = []
        photos.reserveCapacity((file.count - 1) * partSize)
        for index in 1..<file.count { photos += parts[index] ?? [] }
        return try read(file.part(0)) { try $0.state(photos) }
    }

    private static func read<Value>(_ data: Data, _ value: (inout ByteReader) throws -> Value) throws -> Value {
        try data.withUnsafeBytes { bytes in
            var reader = ByteReader(bytes)
            guard try reader.number() == format else { throw CompactCoding.Mismatch() }
            let result = try value(&reader)
            guard reader.isAtEnd else { throw CompactCoding.Mismatch() }
            return result
        }
    }

    // MARK: Writing

    static func write(_ state: LibraryState, to file: URL, key: SymmetricKey) async throws {
        let count = (state.photos.count + partSize - 1) / partSize
        try await SealedFile.write(to: file, kind: kind, key: key, count: 1 + count) { index in
            var writer = ByteWriter()
            writer.write(number: format)
            if index == 0 { try writer.write(state) } else {
                try writer.write(list: state.photos.dropFirst((index - 1) * partSize).prefix(partSize)) { try $0.write($1) }
            }
            return Data(writer.bytes)
        }
    }
}

extension LibraryState {
    /// Without what was going on only then.
    var atRest: LibraryState {
        var state = self
        if state.sync.phase != .off { state.sync.phase = .idle }
        (state.sync.upload, state.sync.uploadPause) = (nil, nil)
        for look in [\LibraryState.tagging.look, \.faceFinding.look] { (state[keyPath: look].isRunning, state[keyPath: look].pause) = (false, nil) }
        return state
    }
}

// MARK: Photos

/// Which fields of a photo are there, and those that are only yes or no.
private struct PhotoFlags: OptionSet {
    let rawValue: UInt64
    static func flag(_ number: UInt64) -> PhotoFlags { PhotoFlags(rawValue: 1 << number) }
    static let isVideo = flag(0), isFavorite = flag(1), isHidden = flag(2), isNoPick = flag(3), isLive = flag(4), hasRaw = flag(5)
    static let duration = flag(6), camera = flag(7), taken = flag(8), place = flag(9), caption = flag(10), trashed = flag(11), shownEdit = flag(12), burst = flag(13)
    static let tags = flag(14), foundTags = flag(15), people = flag(16), faces = flag(17), edits = flag(18)
    /// The app once filled in places without asking. What it wrote then can have
    /// this. Nothing sets it now, and such a place doesn't count.
    static let isPlaceFound = flag(19)
    static let isPlaceOwn = flag(20), isPlaceRemoved = flag(21)

    init(rawValue: UInt64) { self.rawValue = rawValue }

    init(_ photo: Photo) {
        self = []
        func note(_ flag: PhotoFlags, _ isSet: Bool) { if isSet { insert(flag) } }
        note(.isVideo, photo.kind == .video)
        note(.isFavorite, photo.isFavorite)
        note(.isHidden, photo.isHidden)
        note(.isNoPick, !photo.isPick)
        note(.isLive, photo.isLive)
        note(.hasRaw, photo.hasRaw)
        note(.duration, photo.duration != nil)
        note(.camera, photo.camera != nil)
        note(.taken, photo.taken != nil)
        note(.place, photo.place != nil)
        note(.caption, !photo.caption.isEmpty)
        note(.trashed, photo.trashed != nil)
        note(.shownEdit, photo.shownEdit != nil)
        note(.burst, photo.burst != nil)
        note(.tags, !photo.tags.isEmpty)
        note(.foundTags, !photo.foundTags.isEmpty)
        note(.people, !photo.people.isEmpty)
        note(.faces, !photo.faces.isEmpty)
        note(.edits, !photo.edits.isEmpty)
        note(.isPlaceOwn, photo.placeOrigin == .person)
        note(.isPlaceRemoved, photo.placeOrigin == .removed)
    }
}

extension ByteWriter {
    mutating func write<Element>(list: some Collection<Element>, _ write: (inout ByteWriter, Element) throws -> Void) rethrows {
        self.write(count: list.count)
        for element in list { try write(&self, element) }
    }

    /// By hand and not with ``CompactCoding``, which takes ten times as long. A
    /// large library has tens of thousands of them.
    mutating func write(_ photo: Photo) throws {
        write(number: PhotoFlags(photo).rawValue)
        write(text: photo.id)
        write(text: photo.name)
        write(signed: Int64(photo.width))
        write(signed: Int64(photo.height))
        write(signed: photo.originalBytes)
        write(date: photo.added)
        write(signed: Int64(photo.onDevice.rawValue))
        if let duration = photo.duration { write(double: duration) }
        if let camera = photo.camera { write(shared: camera) }
        if let taken = photo.taken {
            write(date: taken.date)
            write(signed: Int64(taken.offset))
        }
        if let place = photo.place {
            write(double: place.latitude)
            write(double: place.longitude)
        }
        if !photo.caption.isEmpty { write(text: photo.caption) }
        if let trashed = photo.trashed { write(date: trashed) }
        if let edit = photo.shownEdit { write(text: edit) }
        if let burst = photo.burst { write(shared: burst) }
        if !photo.tags.isEmpty { write(list: photo.tags) { $0.write(shared: $1) } }
        if !photo.foundTags.isEmpty { write(list: photo.foundTags) { $0.write(shared: $1) } }
        if !photo.people.isEmpty { write(list: photo.people) { $0.write(shared: $1) } }
        if !photo.faces.isEmpty {
            write(list: photo.faces) { writer, face in
                writer.write(text: face.id)
                for number in [face.area.x, face.area.y, face.area.width, face.area.height] { writer.write(double: number) }
                writer.write(byte: face.person == nil ? 0 : face.isGuess ? 1 : 2)
                if let person = face.person { writer.write(shared: person) }
            }
        }
        // Few photos have any.
        if !photo.edits.isEmpty { write(data: try JSONEncoder().encode(photo.edits)) }
    }
}

extension ByteReader {
    mutating func list<Element>(_ element: (inout ByteReader) throws -> Element) throws -> [Element] {
        let count = try count()
        var result: [Element] = []
        result.reserveCapacity(count)
        for _ in 0..<count { result.append(try element(&self)) }
        return result
    }

    private mutating func int() throws -> Int { Int(clamping: try signed()) }

    mutating func photo() throws -> Photo {
        let flags = PhotoFlags(rawValue: try number())
        func has(_ flag: PhotoFlags) -> Bool { flags.contains(flag) }
        var photo = Photo(
            id: try text(), name: try text(), kind: has(.isVideo) ? .video : .image, width: try int(), height: try int(), originalBytes: try signed(), added: try date(),
            isFavorite: has(.isFavorite), isHidden: has(.isHidden), isPick: !has(.isNoPick), isLive: has(.isLive), hasRaw: has(.hasRaw),
            onDevice: PictureSizes(rawValue: try int()))
        if has(.duration) { photo.duration = try double() }
        if has(.camera) { photo.camera = try sharedText() }
        if has(.taken) { photo.taken = CaptureDate(date: try date(), offset: try int()) }
        if has(.place) { photo.place = Place(latitude: try double(), longitude: try double()) }
        if has(.isPlaceFound) { photo.place = nil }
        photo.placeOrigin = has(.isPlaceOwn) ? .person : has(.isPlaceRemoved) ? .removed : .file
        if has(.caption) { photo.caption = try text() }
        if has(.trashed) { photo.trashed = try date() }
        if has(.shownEdit) { photo.shownEdit = try text() }
        if has(.burst) { photo.burst = try sharedText() }
        if has(.tags) { photo.tags = try list { try $0.sharedText() } }
        if has(.foundTags) { photo.foundTags = Set(try list { try $0.sharedText() }) }
        if has(.people) { photo.people = try list { try $0.sharedText() } }
        if has(.faces) {
            photo.faces = try list { reader in
                let id = try reader.text(), area = FaceArea(x: try reader.double(), y: try reader.double(), width: try reader.double(), height: try reader.double())
                let name = try reader.byte()
                return Face(id: id, area: area, person: name == 0 ? nil : try reader.sharedText(), isGuess: name == 1)
            }
        }
        if has(.edits) { photo.edits = try JSONDecoder().decode([PhotoEdit].self, from: try data()) }
        return photo
    }
}

// MARK: Everything else

extension ByteWriter {
    /// A photo's place in the list, so that its long ID is there only once.
    private mutating func write(photo: EntityID, _ places: [EntityID: Int]) {
        guard let place = places[photo] else {
            write(number: 0)
            return write(shared: photo)
        }
        write(count: place + 1)
    }

    fileprivate mutating func write(_ state: LibraryState) throws {
        let places = Dictionary(zip(state.photos.lazy.map(\.id), 0...)) { first, _ in first }
        write(list: state.albums) { writer, album in
            for text in [album.id, album.name, album.kind.rawValue, album.parent ?? "", album.order, album.cover ?? ""] { writer.write(shared: text) }
            writer.write(list: album.photos) { $0.write(photo: $1, places) }
        }
        func note(_ face: FaceRef, in writer: inout ByteWriter) {
            writer.write(photo: face.photo, places)
            writer.write(text: face.face)
        }
        write(list: state.faceGroups) { writer, group in
            note(group.id, in: &writer)
            writer.write(shared: group.likely ?? "")
            writer.write(list: group.faces) { note($1, in: &$0) }
        }
        write(list: state.similar) { writer, group in writer.write(list: group.photos) { $0.write(photo: $1, places) } }
        var rest = state
        (rest.photos, rest.albums, rest.faceGroups, rest.similar) = ([], [], [], [])
        write(data: try JSONEncoder().encode(rest))
    }
}

extension ByteReader {
    private mutating func photo(in photos: [Photo]) throws -> EntityID {
        let number = try number()
        if number == 0 { return try sharedText() }
        guard number <= UInt64(photos.count) else { throw CompactCoding.Mismatch() }
        return photos[Int(number) - 1].id
    }

    fileprivate mutating func state(_ photos: [Photo]) throws -> LibraryState {
        func some(_ text: String) -> String? { text.isEmpty ? nil : text }
        func face(_ reader: inout ByteReader) throws -> FaceRef { FaceRef(photo: try reader.photo(in: photos), face: try reader.text()) }
        let albums = try list { reader in
            let id = try reader.sharedText(), name = try reader.sharedText()
            guard let kind = Album.Kind(rawValue: try reader.sharedText()) else { throw CompactCoding.Mismatch() }
            return Album(
                id: id, name: name, kind: kind, parent: some(try reader.sharedText()), order: try reader.sharedText(), cover: some(try reader.sharedText()),
                photos: try reader.list { try $0.photo(in: photos) })
        }
        let groups = try list { reader in
            let id = try face(&reader), likely = some(try reader.sharedText())
            return FaceGroup(id: id, faces: try reader.list(face), likely: likely)
        }
        let similar = try list { reader in SimilarGroup(photos: try reader.list { try $0.photo(in: photos) }) }
        var state = try JSONDecoder().decode(LibraryState.self, from: data())
        (state.photos, state.albums, state.faceGroups, state.similar) = (photos, albums, groups, similar)
        return state
    }
}
