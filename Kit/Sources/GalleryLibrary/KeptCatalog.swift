import Crypto
import Foundation
import SyncKit

/// The catalog as it was the last time the app wrote it down, so that a start
/// needn't read every document again.
///
/// It's in a file next to the library, sealed with a key that only this device
/// has. It doesn't sync and isn't in a backup. Nothing is lost without it.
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
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return try? await open(data, key)
    }

    private static func open(_ data: Data, _ key: SymmetricKey) async throws -> KeptCatalog {
        let sealed = try CompactCoding.decode(Sealed.self, from: data)
        guard let first = sealed.parts.first else { throw CompactCoding.Mismatch() }
        let head = try CompactCoding.decode(Head.self, from: sealed.open(first, 0, key))
        guard head.format == format else { throw CompactCoding.Mismatch() }
        var catalog = Catalog()
        catalog.albums = Dictionary(head.albums.map { ($0.album.id, $0) }) { first, _ in first }
        catalog.people = Dictionary(head.people.map { ($0.person.id, $0) }) { first, _ in first }
        (catalog.library, catalog.sorted, catalog.similar) = (head.library, head.sorted, head.similar)
        catalog.photos.reserveCapacity((sealed.parts.count - 1) * partSize)
        try await withThrowingTaskGroup(of: (photos: [PhotoEntry], prints: [(String, FacePrints)]).self) { group in
            for (index, part) in sealed.parts.enumerated().dropFirst() {
                group.addTask {
                    let part = try CompactCoding.decode(Part.self, from: sealed.open(part, index, key))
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
        let photos = Array(catalog.photos.values), prints = Array(catalog.prints), id = UUID().uuidString
        func count(_ all: Int) -> Int { (all + Self.partSize - 1) / Self.partSize }
        let first = count(photos.count), parts = 1 + first + count(prints.count)
        let sealed = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for index in 0..<parts {
                group.addTask {
                    try Task.checkCancellation()
                    func some<Element>(_ all: [Element], _ number: Int) -> ArraySlice<Element> { all.dropFirst(number * Self.partSize).prefix(Self.partSize) }
                    let bytes = if index == 0 { try CompactCoding.encode(head) } else if index <= first {
                        try CompactCoding.encode(Part(photos: Array(some(photos, index - 1))))
                    } else {
                        try CompactCoding.encode(Part(prints: some(prints, index - 1 - first).map { id, prints in
                            Prints(id: id, photo: prints.photo, round: prints.round, numbers: prints.prints.mapValues(Self.data))
                        }))
                    }
                    return (index, try Sealed.seal(bytes, id, index, parts, key))
                }
            }
            var all = [Data](repeating: Data(), count: parts)
            for try await (index, data) in group { all[index] = data }
            return Sealed(id: id, parts: all)
        }
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        try CompactCoding.encode(sealed).write(to: file, options: options)
        #if canImport(Darwin)
        var values = URLResourceValues(), file = file
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
        #endif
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

/// The file: parts that are sealed one by one.
private struct Sealed: Codable {
    /// Another one for each time it's written.
    var id: String
    var parts: [Data]

    /// Says which part of which file it is, so that none can take the place of
    /// another.
    private static func name(_ id: String, _ index: Int, _ count: Int) -> Data { Data("localgallery/catalog/\(id)/\(index)/\(count)".utf8) }

    static func seal(_ bytes: Data, _ id: String, _ index: Int, _ count: Int, _ key: SymmetricKey) throws -> Data {
        let nonce = AES.GCM.Nonce(), box = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: name(id, index, count))
        return Data(nonce) + box.ciphertext + box.tag
    }

    func open(_ part: Data, _ index: Int, _ key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: part), using: key, authenticating: Self.name(id, index, parts.count))
    }
}
