#if os(macOS)
import Foundation
import SQLite3

/// Can a sandboxed app read Photos' own database, and does it hold the people
/// and titles that PhotoKit doesn't give out?
enum DatabaseCheck {
    /// Tries the usual place without asking, to see what permission for Photos
    /// alone allows.
    static func triesUsualPlace() -> Section {
        var section = Section(title: "Photos' folder without picking it")
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return section }
        let library = URL(fileURLWithPath: String(cString: home)).appending(path: "Pictures/Photos Library.photoslibrary")
        do {
            let handle = try FileHandle(forReadingFrom: library.appending(path: "database/Photos.sqlite"))
            section.add("Database", try handle.read(upToCount: 16)?.count == 16 ? "readable" : "empty")
            try handle.close()
        } catch { section.add("Database", "not readable, \(Describe.error(error))") }
        return section
    }

    /// Reads a copy of the library's database. The copy is deleted at the end.
    @concurrent
    static func run(library: URL, uuids: Set<String>?, progress: @escaping @Sendable (String) -> Void) async -> Section {
        var section = Section(title: "Photos' database, after picking the library")
        let isScoped = library.startAccessingSecurityScopedResource()
        defer { if isScoped { library.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let copy = folder.appending(path: "Photos.sqlite")
        progress("Copying the database")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = library.appending(path: "database/Photos.sqlite")
            try files.copyItem(at: source, to: copy)
            section.add("Database", "copied")
            // Changes that aren't in the main file yet. SQLite makes the third
            // file, -shm, again by itself.
            let log = library.appending(path: "database/Photos.sqlite-wal")
            do {
                try files.copyItem(at: log, to: folder.appending(path: "Photos.sqlite-wal"))
                section.add("Write-ahead log", "copied")
            } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                section.add("Write-ahead log", "none")
            }
        } catch {
            section.add("Copying failed", Describe.error(error))
            return section
        }
        progress("Reading the database")
        read(copy, uuids: uuids, into: &section)
        return section
    }

    static func read(_ file: URL, uuids: Set<String>?, into section: inout Section) {
        guard let database = Database(file) else { return section.add("Opening the copy", "failed") }
        section.add("Check of the copy", database.isSound ? "sound" : "damaged")
        section.add("Model version", database.modelVersion.map(String.init) ?? "unknown")

        let assets = "FROM ZASSET WHERE ZTRASHEDSTATE = 0"
        let person = database.columns(of: "ZDETECTEDFACE").contains("ZPERSONFORFACE") ? "ZPERSONFORFACE" : "ZPERSON"
        let asset = database.columns(of: "ZDETECTEDFACE").contains("ZASSETFORFACE") ? "ZASSETFORFACE" : "ZASSET"
        let named = "ZPERSON.ZFULLNAME IS NOT NULL AND ZPERSON.ZFULLNAME <> ''"
        let faces = """
            FROM ZDETECTEDFACE JOIN ZPERSON ON ZPERSON.Z_PK = ZDETECTEDFACE.\(person) \
            JOIN ZASSET ON ZASSET.Z_PK = ZDETECTEDFACE.\(asset) WHERE ZASSET.ZTRASHEDSTATE = 0 AND \(named)
            """
        let attributes = "FROM ZADDITIONALASSETATTRIBUTES A JOIN ZASSET ON ZASSET.Z_PK = A.ZASSET"
        var queries = [
            ("Photos and videos, not deleted", "SELECT COUNT(*) \(assets)"),
            ("Hidden", "SELECT COUNT(*) \(assets) AND ZHIDDEN = 1"),
            ("People with a name", "SELECT COUNT(*) FROM ZPERSON WHERE \(named)"),
            ("Faces of people with a name", "SELECT COUNT(*) \(faces)"),
            ("Of those, with a position and size", "SELECT COUNT(*) \(faces) AND ZDETECTEDFACE.ZSIZE > 0 AND ZDETECTEDFACE.ZCENTERX > 0"),
            ("Photos with a named person", "SELECT COUNT(DISTINCT ZASSET.Z_PK) \(faces)"),
            ("With a title", "SELECT COUNT(*) \(attributes) WHERE ZASSET.ZTRASHEDSTATE = 0 AND A.ZTITLE <> ''"),
            // PhotoKit gives this out only from macOS 27.3.
            ("With a time zone", "SELECT COUNT(*) \(attributes) WHERE ZASSET.ZTRASHEDSTATE = 0 AND A.ZTIMEZONENAME <> ''"),
        ]
        // PhotoKit leaves some photos out, such as hidden ones. So count what
        // the scanned photos have, to compare like with like.
        let isScanned = uuids.map(database.remember) ?? false
        func compared(_ label: String, _ query: String) {
            queries.append((label, query))
            if isScanned { queries.append((label + ", on scanned photos", query + " AND ZASSET.ZUUID IN (SELECT ZUUID FROM SCANNED)")) }
        }
        compared("With a caption", """
            SELECT COUNT(*) \(attributes) JOIN ZASSETDESCRIPTION D ON D.Z_PK = A.ZASSETDESCRIPTION \
            WHERE ZASSET.ZTRASHEDSTATE = 0 AND D.ZLONGDESCRIPTION <> ''
            """)
        // The number in this column's name changes with nearly every macOS.
        if let keyword = database.columns(of: "Z_1KEYWORDS").first(where: { $0.wholeMatch(of: /Z_\d+KEYWORDS/) != nil }) {
            compared("Keywords on photos, all together", """
                SELECT COUNT(\(keyword)) FROM Z_1KEYWORDS K JOIN ZADDITIONALASSETATTRIBUTES A ON A.Z_PK = K.Z_1ASSETATTRIBUTES \
                JOIN ZASSET ON ZASSET.Z_PK = A.ZASSET WHERE ZASSET.ZTRASHEDSTATE = 0
                """)
        } else { section.add("Keywords", "no table found") }
        for (label, query) in queries {
            if let count = database.count(query) { section.add(label, count) } else { section.add(label, "not readable, SQLite \(database.lastError)") }
        }
        if let uuids {
            let known = Set(database.texts("SELECT ZUUID \(assets)"))
            section.add("Photos from the scan that are in the database", "\(uuids.intersection(known).count) of \(uuids.count)")
        } else { section.add("Photos from the scan", "scan first to compare them") }
    }
}

/// Just enough SQLite to count.
final class Database {
    private var handle: OpaquePointer?

    init?(_ file: URL) {
        // Writable, because it's a copy and SQLite has to work the log in.
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
    }

    deinit { sqlite3_close(handle) }

    var lastError: Int32 { sqlite3_extended_errcode(handle) }
    var isSound: Bool { texts("PRAGMA quick_check(1)") == ["ok"] }

    /// `PLModelVersion`, in a property list that Core Data keeps.
    var modelVersion: Int? {
        rows("SELECT Z_PLIST FROM Z_METADATA") { statement -> Int? in
            guard let bytes = sqlite3_column_blob(statement, 0) else { return nil }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            return list?["PLModelVersion"] as? Int
        }?.first ?? nil
    }

    func columns(of table: String) -> [String] { texts("SELECT name FROM pragma_table_info('\(table)')") }
    func count(_ query: String) -> Int? { rows(query) { Int(sqlite3_column_int64($0, 0)) }?.first }
    func texts(_ query: String) -> [String] {
        (rows(query) { sqlite3_column_text($0, 0).map { String(cString: $0) } } ?? []).compactMap(\.self)
    }

    /// Puts the identifiers in a temporary table, `SCANNED`.
    func remember(_ uuids: Set<String>) -> Bool {
        guard sqlite3_exec(handle, "CREATE TEMP TABLE SCANNED (ZUUID TEXT PRIMARY KEY); BEGIN", nil, nil, nil) == SQLITE_OK else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "INSERT INTO SCANNED VALUES (?)", -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        for uuid in uuids {
            // SQLite reads the text before this returns.
            let isDone = uuid.withCString { text in
                sqlite3_bind_text(statement, 1, text, -1, nil) == SQLITE_OK && sqlite3_step(statement) == SQLITE_DONE
            }
            guard isDone, sqlite3_reset(statement) == SQLITE_OK else { return false }
        }
        return sqlite3_exec(handle, "COMMIT", nil, nil, nil) == SQLITE_OK
    }

    /// `nil` when the query fails, such as for a table that isn't there.
    private func rows<T>(_ query: String, _ read: (OpaquePointer) -> T) -> [T]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(read(statement))
            case SQLITE_DONE: return result
            default: return nil
            }
        }
    }
}
#endif
