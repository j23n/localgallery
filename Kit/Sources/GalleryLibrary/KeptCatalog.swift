import Crypto
import Foundation
import SyncKit

/// The catalog as it was the last time the app wrote it down, so that a start
/// needn't read every document again.
///
/// It's in a ``SealedFile``. Nothing is lost without it.
struct KeptCatalog: Sendable {
    var catalog: Catalog
    /// The catalog has everything up to here.
    var bookmark: Bookmark
    /// The version of the app that worked it out. Another one may read the
    /// documents in another way.
    var version: String
    /// Whether the faces and the similar photos were sorted for all of it.
    var isSorted: Bool, isGrouped: Bool

    /// Raise it when a field means something else than before.
    private static let format = 1
    private static let kind = "catalog"
    /// How many photos are in one part of the file. Several parts are sealed
    /// and opened at the same time.
    private static let partSize = 1000

    /// What's there only once. It's the file's first part.
    private struct Head: Codable {
        var format: Int
        var version: String
        var bookmark: String
        var isSorted: Bool, isGrouped: Bool
        var albums: [AlbumEntry], people: [PersonEntry]
        var library: LibraryEntry
        var sorted: FaceSorter.Result
        var similar: [[String]]
    }

    private struct Prints: Codable {
        var id: String
        var photo: String
        var round: String
        var numbers: [String: Data]
    }

    private struct Part: Codable {
        var photos: [PhotoEntry] = []
        var prints: [Prints] = []
    }

    static func file(of library: URL) -> URL { library.deletingLastPathComponent().appendingPathComponent(library.lastPathComponent + ".catalog") }

    // MARK: Reading

    /// Nil when there's none, or it's of no use anymore.
    static func read(from file: URL, key: SymmetricKey) async -> KeptCatalog? {
        guard let file = SealedFile(reading: file, kind: kind, key: key) else { return nil }
        return try? await open(file)
    }

    private static func open(_ file: SealedFile) async throws -> KeptCatalog {
        let head = try CompactCoding.decode(Head.self, from: file.part(0))
        guard head.format == format else { throw CompactCoding.Mismatch() }
        var catalog = Catalog()
        catalog.albums = Dictionary(head.albums.map { ($0.album.id, $0) }) { first, _ in first }
        catalog.people = Dictionary(head.people.map { ($0.person.id, $0) }) { first, _ in first }
        (catalog.library, catalog.sorted, catalog.similar) = (head.library, head.sorted, head.similar)
        catalog.photos.reserveCapacity((file.count - 1) * partSize)
        try await withThrowingTaskGroup(of: (photos: [PhotoEntry], prints: [(String, FacePrints)]).self) { group in
            for index in 1..<file.count {
                group.addTask {
                    let part = try CompactCoding.decode(Part.self, from: file.part(index))
                    return (part.photos, part.prints.map { ($0.id, FacePrints(photo: $0.photo, round: $0.round, prints: $0.numbers.mapValues(numbers))) })
                }
            }
            for try await part in group {
                for entry in part.photos { catalog.photos[entry.photo.id] = entry }
                for (id, prints) in part.prints { catalog.prints[id] = prints }
            }
        }
        let bookmark = try JSONDecoder().decode(Bookmark.self, from: Data(head.bookmark.utf8))
        return KeptCatalog(catalog: catalog, bookmark: bookmark, version: head.version, isSorted: head.isSorted, isGrouped: head.isGrouped)
    }

    // MARK: Writing

    func write(to file: URL, key: SymmetricKey) async throws {
        let head = Head(
            format: Self.format, version: version, bookmark: String(decoding: try JSONEncoder().encode(bookmark), as: UTF8.self), isSorted: isSorted, isGrouped: isGrouped,
            albums: Array(catalog.albums.values), people: Array(catalog.people.values), library: catalog.library, sorted: catalog.sorted, similar: catalog.similar)
        let photos = Array(catalog.photos.values), prints = Array(catalog.prints)
        func count(_ all: Int) -> Int { (all + Self.partSize - 1) / Self.partSize }
        let first = count(photos.count)
        try await SealedFile.write(to: file, kind: Self.kind, key: key, count: 1 + first + count(prints.count)) { index in
            func some<Element>(_ all: [Element], _ number: Int) -> ArraySlice<Element> { all.dropFirst(number * Self.partSize).prefix(Self.partSize) }
            if index == 0 { return try CompactCoding.encode(head) }
            if index <= first { return try CompactCoding.encode(Part(photos: Array(some(photos, index - 1)))) }
            return try CompactCoding.encode(Part(prints: some(prints, index - 1 - first).map { id, prints in
                Prints(id: id, photo: prints.photo, round: prints.round, numbers: prints.prints.mapValues(Self.data))
            }))
        }
    }

    /// As they are in memory, because to work out their length again would take
    /// longer than everything else.
    private static func data(_ numbers: [Float]) -> Data { numbers.withUnsafeBytes { Data($0) } }

    @Sendable private static func numbers(_ data: Data) -> [Float] {
        data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count - bytes.count % 4, by: 4).map { bytes.loadUnaligned(fromByteOffset: $0, as: Float.self) }
        }
    }
}
