import Crypto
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
    /// The version of their picture, which is in the name of its file.
    var portrait: String?
    /// True when someone chose the picture here. Nil when the app picked it.
    var chosen: Bool?
    /// This app's note of where the picture is from. It says nothing without the
    /// key, and People doesn't need it.
    var source: String?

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

/// What People leaves for this app.
public struct PeopleNames: Hashable, Sendable {
    public var entries: [PeopleEntry]
    /// Whether People wants a picture of everyone who's linked.
    public var wantsPortraits: Bool

    public init(_ entries: [PeopleEntry], wantsPortraits: Bool = false) {
        self.entries = entries
        self.wantsPortraits = wantsPortraits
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
    /// From this app, one for each version of a picture.
    static func portrait(_ version: String) -> String { portraits + version + ".sealed" }
    private static let portraits = "portrait-"

    struct Names: Codable {
        var version: Int
        var madeAt: Date
        var people: [PeopleEntry]
        var portraits: Bool?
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
    public func names() throws -> PeopleNames? {
        guard has(Self.names) else { return nil }
        guard let key = try namesKey.read() else { throw Unknown() }
        let names = try Self.decoder.decode(Names.self, from: SealedFolder(folder, key: key).read(Self.names))
        guard names.version == Self.version else { throw Unknown() }
        return PeopleNames(names.people, wantsPortraits: names.portraits ?? false)
    }

    /// What this app left. Nil when it left nothing that can be read.
    func photos() -> [PhotosOfEntry]? {
        guard has(Self.photos), let key = try? photosKey.read(),
            let data = try? SealedFolder(folder, key: key).read(Self.photos)
        else { return nil }
        return try? Self.decoder.decode(Photos.self, from: data).people
    }

    /// Leaves the photos, with the pictures of everyone if there are any.
    /// - Parameters:
    ///   - portraits: nil when People doesn't want them. Then those that are
    ///     there are deleted.
    ///   - cut: makes a JPEG.
    /// - Returns: whether all pictures are there. Someone whose picture can't be
    ///   made right now keeps the last one, if it may still be shown.
    @discardableResult
    public func write(
        _ photos: [PhotosOfEntry], _ portraits: EntryPortraits? = nil, at now: Date,
        cut: (EntryPortrait) async throws -> Data = { _ in throw CocoaError(.featureUnsupported) }
    ) async throws -> Bool {
        let before = Dictionary((self.photos() ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sealed = SealedFolder(folder, key: try photosKey.readOrMake())
        try sealed.prepare()
        var isComplete = true
        var photos = photos
        for index in photos.indices {
            let id = photos[index].id
            guard let portraits, let best = portraits.best(for: id) else { continue }
            let source = sealed.name(for: best.portrait.source)
            let old = before[id].flatMap { old in old.portrait.map { has(Self.portrait($0)) } == true ? old : nil }
            if let old, old.source == source {
                photos[index].portrait = old.portrait
            } else {
                do {
                    let picture = try await cut(best.portrait), version = Self.version(of: picture)
                    try sealed.write(picture, as: Self.portrait(version))
                    photos[index].portrait = version
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    isComplete = false
                    if let old, portraits.has(for: id, { sealed.name(for: $0.source) == old.source }) {
                        (photos[index].portrait, photos[index].chosen) = (old.portrait, old.chosen)
                        photos[index].source = old.source
                    }
                    continue
                }
            }
            photos[index].source = source
            photos[index].chosen = best.isChosen ? true : nil
        }
        try Task.checkCancellation()
        let content = Photos(version: Self.version, madeAt: now, people: photos)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try sealed.write(encoder.encode(content), as: Self.photos)
        // Only now, because People may still read what was there before.
        try removePortraits(except: Set(photos.compactMap(\.portrait).map(Self.portrait)))
        return isComplete
    }

    /// Deletes what this app left, with its key.
    public func clear() throws {
        if has(Self.photos) { try FileManager.default.removeItem(at: folder.appendingPathComponent(Self.photos)) }
        try removePortraits(except: [])
        try photosKey.delete()
    }

    private func removePortraits(except kept: Set<String>) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasPrefix(Self.portraits) && !kept.contains(name) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// The first half of the hash, as 32 digits.
    static func version(of picture: Data) -> String {
        SHA256.hash(data: picture).prefix(16).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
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
