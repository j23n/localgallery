import Crypto
import Foundation
import GalleryModel
import SyncKit

/// What the documents say, in an encrypted database next to the library. The
/// app reads from it what it needs just then, instead of every document at each
/// start and instead of holding all of it in memory.
///
/// The documents are the truth. Nothing is lost without the index, and the app
/// can make it again at any time.
final class CatalogIndex {
    /// Raise the first number when something is written in another way than
    /// before. Photos are written as in the ``KeptState``.
    private static let format = 1 * 1000 + Int(KeptState.format)

    /// How far the index is.
    struct Progress: Codable, Equatable {
        var bookmark: Bookmark?
        /// The version of the app that read all of the documents. Another one
        /// may read them in another way.
        var version = ""
        /// Whether the faces and the similar photos were sorted for all of it.
        var isSorted = false, isGrouped = false
    }

    /// What's there only once.
    enum Part: String { case library, faces, similar, progress }
    enum Kind: Int { case album, person }

    private let database: IndexDatabase
    /// Whether it began empty.
    let isNew: Bool
    /// Set once something can't be read or written. Then the index is of no use
    /// anymore.
    private(set) var hasFailed = false
    private var isClosed = false

    // MARK: Opening

    static func folder(of library: URL) -> URL { library.deletingLastPathComponent().appendingPathComponent(library.lastPathComponent + ".index") }

    /// Opens the index, or a new one when it's damaged or missing. Without a key
    /// or without room for it, it's only in memory.
    static func open(for library: URL, key: SymmetricKey?) throws -> CatalogIndex {
        guard let key else { return try CatalogIndex(nil, key: Data()) }
        // Another use of the same key gets another one.
        let own = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("localgallery/index".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
        let folder = folder(of: library), file = folder.appendingPathComponent("catalog")
        if let index = try? CatalogIndex(file, key: own) { return index }
        return try make(folder, file, own)
    }

    /// Opens a new one in the place of one that failed.
    static func replace(for library: URL, key: SymmetricKey?) throws -> CatalogIndex {
        try? FileManager.default.removeItem(at: folder(of: library))
        return try open(for: library, key: key)
    }

    private static func make(_ folder: URL, _ file: URL, _ key: Data) throws -> CatalogIndex {
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if canImport(Darwin)
            var values = URLResourceValues(), folder = folder
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            #endif
            return try CatalogIndex(file, key: key)
        } catch { return try CatalogIndex(nil, key: Data()) }
    }

    private init(_ file: URL?, key: Data) throws {
        database = try IndexDatabase(file, key: key)
        var format = 0
        try database.run("PRAGMA user_version") { format = $0.number(0) }
        isNew = format == 0
        guard isNew else {
            guard format == Self.format else { throw CompactCoding.Mismatch() }
            return
        }
        for table in [
            "parts (id TEXT PRIMARY KEY, data BLOB NOT NULL) WITHOUT ROWID",
            // What a photo's document says, and what the screens show of it.
            "photos (id TEXT PRIMARY KEY, entry BLOB NOT NULL)",
            "shown (id TEXT PRIMARY KEY, data BLOB NOT NULL)",
            // Who is on photos with faces, to sort them without reading the rest.
            "people (photo TEXT PRIMARY KEY, data BLOB NOT NULL)",
            // The photos that came from another app, by their IDs there.
            "sources (photo TEXT NOT NULL, source TEXT NOT NULL, PRIMARY KEY (photo, source)) WITHOUT ROWID",
            "prints (id TEXT PRIMARY KEY, photo TEXT NOT NULL, round TEXT NOT NULL, data BLOB NOT NULL)",
            "others (id TEXT PRIMARY KEY, kind INTEGER NOT NULL, data BLOB NOT NULL)",
        ] { try database.write("CREATE TABLE " + table) }
        try database.write("CREATE INDEX prints_photo ON prints (photo)")
        try database.write("CREATE INDEX prints_round ON prints (round)")
        try database.write("PRAGMA user_version = \(Self.format)")
        try database.commit()
    }

    func close() {
        isClosed = true
        database.close()
    }

    private func trying<Result>(_ instead: Result, _ work: () throws -> Result) -> Result {
        guard !hasFailed, !isClosed else { return instead }
        do { return try work() } catch {
            hasFailed = true
            return instead
        }
    }

    private func write(_ sql: String, _ values: [IndexDatabase.Value] = []) { trying(()) { try database.write(sql, values) } }

    /// Writes down everything since the last time, or nothing of it.
    func commit() { trying(()) { try database.commit() } }

    // MARK: Parts

    func part<Value: Decodable>(_ part: Part, as type: Value.Type) -> Value? {
        trying(nil) {
            var result: Value?
            try database.run("SELECT data FROM parts WHERE id = ?", [.text(part.rawValue)]) { result = try CompactCoding.decode(Value.self, from: $0.blob(0)) }
            return result
        }
    }

    func write(_ part: Part, _ value: some Encodable) {
        trying(()) { try database.write("INSERT OR REPLACE INTO parts VALUES (?, ?)", [.text(part.rawValue), .blob(CompactCoding.encode(value))]) }
    }

    // MARK: Albums and people

    func others<Value: Decodable>(_ kind: Kind, as type: Value.Type) -> [String: Value] {
        trying([:]) {
            var result: [String: Value] = [:]
            try database.run("SELECT id, data FROM others WHERE kind = ?", [.number(kind.rawValue)]) { result[$0.text(0)] = try CompactCoding.decode(Value.self, from: $0.blob(1)) }
            return result
        }
    }

    func write(_ kind: Kind, _ id: String, _ value: (some Encodable)?) {
        trying(()) {
            guard let value else { return try database.write("DELETE FROM others WHERE id = ?", [.text(id)]) }
            try database.write("INSERT OR REPLACE INTO others VALUES (?, ?, ?)", [.text(id), .number(kind.rawValue), .blob(CompactCoding.encode(value))])
        }
    }

    // MARK: Photos

    /// Nil when there's none.
    func entry(_ id: String) -> PhotoEntry? { coded(id).flatMap { data in trying(nil) { try CompactCoding.decode(PhotoEntry.self, from: data) } } }

    func coded(_ id: String) -> Data? {
        trying(nil) {
            var result: Data?
            try database.run("SELECT entry FROM photos WHERE id = ?", [.text(id)]) { result = $0.blob(0) }
            return result
        }
    }

    /// Several at once, in the order of their IDs. Those that aren't there are
    /// left out.
    func entries(_ ids: some Sequence<String>) -> [PhotoEntry] {
        let coded = ids.compactMap(coded)
        return trying([]) { try coded.inParallel { try CompactCoding.decode(PhotoEntry.self, from: $0) } }
    }

    func write(_ entry: PhotoEntry, coded: Data, old: PhotoEntry?) {
        let id = entry.photo.id
        write("INSERT OR REPLACE INTO photos VALUES (?, ?)", [.text(id), .blob(coded)])
        if entry.people != old?.people || old == nil { trying(()) { try write(entry.people, on: id) } }
        if entry.sources.keys != old?.sources.keys {
            write("DELETE FROM sources WHERE photo = ?", [.text(id)])
            for source in entry.sources.keys { write("INSERT INTO sources VALUES (?, ?)", [.text(id), .text(source)]) }
        }
    }

    private func write(_ people: PhotoPeople, on photo: String) throws {
        if people.faces.isEmpty { return try database.write("DELETE FROM people WHERE photo = ?", [.text(photo)]) }
        try database.write("INSERT OR REPLACE INTO people VALUES (?, ?)", [.text(photo), .blob(CompactCoding.encode(people))])
    }

    func delete(_ photo: String) {
        write("DELETE FROM photos WHERE id = ?", [.text(photo)])
        write("DELETE FROM shown WHERE id = ?", [.text(photo)])
        write("DELETE FROM people WHERE photo = ?", [.text(photo)])
        write("DELETE FROM sources WHERE photo = ?", [.text(photo)])
    }

    /// The photos here by their IDs in the other app.
    func sources() -> [String: String] {
        trying([:]) {
            var result: [String: String] = [:]
            try database.run("SELECT source, min(photo) FROM sources GROUP BY source") { result[$0.text(0)] = $0.text(1) }
            return result
        }
    }

    /// What the screens show, and what the library knows about it all the time.
    func shown() -> [(photo: Photo, note: PhotoNote)] {
        trying([]) {
            var coded: [Data] = []
            try database.run("SELECT data FROM shown") { coded.append($0.blob(0)) }
            return try coded.inParallel(sharing: TextPool.init) { data, pool in
                try data.withUnsafeBytes { bytes in
                    var reader = ByteReader(bytes, pool: pool)
                    return try (reader.photo(), PhotoNote(&reader))
                }
            }
        }
    }

    static func code(_ photo: Photo, _ note: PhotoNote) throws -> Data {
        var writer = ByteWriter()
        try writer.write(photo)
        writer.write(note)
        return Data(writer.bytes)
    }

    func write(shown id: String, _ data: Data) { write("INSERT OR REPLACE INTO shown VALUES (?, ?)", [.text(id), .blob(data)]) }

    // MARK: Faces

    struct PrintsNote: Hashable {
        var id: String, photo: String, round: String
    }

    func prints(_ id: String) -> FacePrints? {
        trying(nil) {
            var result: FacePrints?
            try database.run("SELECT photo, round, data FROM prints WHERE id = ?", [.text(id)]) {
                result = try FacePrints(photo: $0.text(0), round: $0.text(1), prints: Self.numbers($0.blob(2)))
            }
            return result
        }
    }

    func write(_ prints: FacePrints?, _ id: String) {
        trying(()) {
            guard let prints else { return try database.write("DELETE FROM prints WHERE id = ?", [.text(id)]) }
            let data = try CompactCoding.encode(prints.prints.mapValues { numbers in numbers.withUnsafeBytes { Data($0) } })
            try database.write("INSERT OR REPLACE INTO prints VALUES (?, ?, ?, ?)", [.text(id), .text(prints.photo), .text(prints.round), .blob(data)])
        }
    }

    /// As they were, because to work out their length again would take longer
    /// than everything else.
    private static func numbers(_ data: Data) throws -> [String: [Float]] {
        try CompactCoding.decode([String: Data].self, from: data).mapValues { data in
            data.withUnsafeBytes { bytes in stride(from: 0, to: bytes.count - bytes.count % 4, by: 4).map { bytes.loadUnaligned(fromByteOffset: $0, as: Float.self) } }
        }
    }

    func rounds() -> [String] {
        trying([]) {
            var result: [String] = []
            try database.run("SELECT DISTINCT round FROM prints") { result.append($0.text(0)) }
            return result
        }
    }

    func allPrints() -> [PrintsNote] {
        trying([]) {
            var result: [PrintsNote] = []
            try database.run("SELECT id, photo, round FROM prints") { result.append(PrintsNote(id: $0.text(0), photo: $0.text(1), round: $0.text(2))) }
            return result
        }
    }

    func prints(of photo: String) -> [String] {
        trying([]) {
            var result: [String] = []
            try database.run("SELECT id FROM prints WHERE photo = ?", [.text(photo)]) { result.append($0.text(0)) }
            return result
        }
    }

    /// The photos with prints from a round, with who is on them and the prints
    /// of their faces. Every device goes by the same one of two documents about
    /// a photo.
    func faces(in round: String) -> [(photo: String, people: PhotoPeople, prints: [String: [Float]])] {
        trying([]) {
            var coded: [(photo: String, people: Data, prints: [Data])] = []
            try database.run("""
                SELECT prints.photo, people.data, prints.data FROM prints JOIN people ON people.photo = prints.photo
                WHERE prints.round = ? ORDER BY prints.photo, prints.id DESC
                """, [.text(round)]) { row in
                let photo = row.text(0)
                if coded.last?.photo == photo { coded[coded.count - 1].prints.append(row.blob(2)) } else { coded.append((photo, row.blob(1), [row.blob(2)])) }
            }
            return try coded.inParallel { photo, people, prints in
                try (photo, CompactCoding.decode(PhotoPeople.self, from: people), prints.reduce(into: [:]) { try $0.merge(Self.numbers($1)) { _, new in new } })
            }
        }
    }
}

extension Array where Element: Sendable {
    /// Does the same with each, several at the same time. The order stays.
    func inParallel<Result: Sendable>(_ work: @Sendable (Element) throws -> Result) throws -> [Result] { try inParallel(sharing: {}) { element, _ in try work(element) } }

    /// - Parameter shared: makes something for those that are done one after the
    ///   other.
    func inParallel<Result: Sendable, Shared>(sharing shared: @Sendable () -> Shared, _ work: @Sendable (Element, Shared) throws -> Result) throws -> [Result] {
        let size = Swift.max(64, count / (4 * ProcessInfo.processInfo.activeProcessorCount) + 1)
        guard count > size else {
            let shared = shared()
            return try map { try work($0, shared) }
        }
        let parts = Parts<Result>()
        DispatchQueue.concurrentPerform(iterations: (count + size - 1) / size) { number in
            let shared = shared()
            parts.note(number, Swift.Result { try self[(number * size)..<Swift.min((number + 1) * size, count)].map { try work($0, shared) } })
        }
        return try parts.all()
    }
}

private final class Parts<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [Int: Result<[Element], any Error>] = [:]

    func note(_ number: Int, _ part: Result<[Element], any Error>) { lock.withLock { parts[number] = part } }

    func all() throws -> [Element] {
        try lock.withLock {
            var result: [Element] = []
            for number in 0..<parts.count { if let part = parts[number] { result += try part.get() } }
            return result
        }
    }
}
