import Foundation
import GalleryModel
import GallerySealed
import GalleryWidgets

/// How many photos there are of someone in the People app, and the link to them.
public struct PhotosOfEntry: Hashable, Codable, Sendable {
    /// Their ID in the People app.
    public var id: String
    public var photos: Int
    public var link: URL

    public init(id: String, photos: Int, link: URL) {
        self.id = id
        self.photos = photos
        self.link = link
    }

    /// Everyone who's linked, isn't hidden and has photos that a grid shows.
    /// Two people in the library who are the same one in People are together.
    public static func all(in state: LibraryState, _ book: PeopleBook) -> [PhotosOfEntry] {
        var ids: [EntityID: String] = [:]
        for person in state.people where !person.isHidden { ids[person.id] = book.entry(of: person)?.id }
        guard !ids.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        for photo in state.photos where photo.isBrowsable {
            for id in Set(photo.people.compactMap { ids[$0] }) { counts[id, default: 0] += 1 }
        }
        return counts.sorted { $0.key < $1.key }.compactMap { id, count in
            WidgetLink.inPeople(id).url.map { PhotosOfEntry(id: id, photos: count, link: $0) }
        }
    }
}

/// The folder where this app and the People app leave a file for each other.
/// Whoever writes a file makes its key. `docs/PEOPLE.md` describes it.
public struct PeopleShare: Sendable {
    /// The file is from another version of People.
    public struct Unknown: Error {}

    static let version = 1
    /// From People.
    static let names = "names-1.sealed"
    /// From this app.
    static let photos = "photos-1.sealed"

    struct Names: Codable {
        var version: Int
        var madeAt: Date
        var people: [PeopleEntry]
    }

    struct Photos: Codable {
        var version: Int
        var madeAt: Date
        var people: [PhotosOfEntry]
    }

    private let folder: URL
    private let namesKey: SealedKey
    private let photosKey: SealedKey

    public init(folder: URL, namesKey: SealedKey, photosKey: SealedKey) {
        self.folder = folder
        self.namesKey = namesKey
        self.photosKey = photosKey
    }

    /// Everyone in People. Nil when there's no file, because People doesn't
    /// share, or doesn't share anymore. It throws when there's a file that can't
    /// be read, such as before the device was unlocked for the first time.
    public func entries() throws -> [PeopleEntry]? {
        guard has(Self.names) else { return nil }
        guard let key = try namesKey.read() else { throw Unknown() }
        let names = try Self.decoder.decode(Names.self, from: SealedFolder(folder, key: key).read(Self.names))
        guard names.version == Self.version else { throw Unknown() }
        return names.people
    }

    /// What this app left. Nil when it left nothing that can be read.
    func photos() -> [PhotosOfEntry]? {
        guard has(Self.photos), let key = try? photosKey.read(),
            let data = try? SealedFolder(folder, key: key).read(Self.photos)
        else { return nil }
        return try? Self.decoder.decode(Photos.self, from: data).people
    }

    /// Leaves the photos.
    public func write(_ photos: [PhotosOfEntry], at now: Date) throws {
        let content = Photos(version: Self.version, madeAt: now, people: photos)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let sealed = SealedFolder(folder, key: try photosKey.readOrMake())
        try sealed.prepare()
        try sealed.write(encoder.encode(content), as: Self.photos)
    }

    /// Deletes what this app left, with its key.
    public func clear() throws {
        if has(Self.photos) { try FileManager.default.removeItem(at: folder.appendingPathComponent(Self.photos)) }
        try photosKey.delete()
    }

    private func has(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
