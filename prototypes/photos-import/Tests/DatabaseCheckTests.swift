import Foundation
import SQLite3
import Testing
@testable import PhotosImportProbe

/// A made-up library with the tables the check reads. The table and column
/// names are those that osxphotos 0.78.3 reads.
struct DatabaseCheckTests {
    private static let tables = """
        CREATE TABLE Z_METADATA (Z_PLIST BLOB);
        CREATE TABLE ZASSET (Z_PK INTEGER, ZUUID TEXT, ZTRASHEDSTATE INTEGER, ZHIDDEN INTEGER);
        CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER, ZASSET INTEGER, ZTITLE TEXT, ZASSETDESCRIPTION INTEGER, ZTIMEZONENAME TEXT);
        CREATE TABLE ZASSETDESCRIPTION (Z_PK INTEGER, ZLONGDESCRIPTION TEXT);
        CREATE TABLE ZPERSON (Z_PK INTEGER, ZFULLNAME TEXT);
        CREATE TABLE ZDETECTEDFACE (Z_PK INTEGER, ZPERSONFORFACE INTEGER, ZASSETFORFACE INTEGER, ZSIZE REAL, ZCENTERX REAL);
        CREATE TABLE Z_1KEYWORDS (Z_1ASSETATTRIBUTES INTEGER, Z_54KEYWORDS INTEGER);
        INSERT INTO ZASSET VALUES (1, 'A', 0, 0), (2, 'B', 0, 1), (3, 'C', 1, 0);
        INSERT INTO ZADDITIONALASSETATTRIBUTES VALUES (11, 1, 'Secret title', 41, 'Europe/Berlin'), (12, 2, NULL, 42, NULL), (13, 3, 'Deleted title', NULL, 'Europe/Berlin');
        INSERT INTO ZASSETDESCRIPTION VALUES (41, 'Secret caption'), (42, NULL);
        INSERT INTO ZPERSON VALUES (21, 'Secret name'), (22, ''), (23, NULL);
        INSERT INTO ZDETECTEDFACE VALUES (31, 21, 1, 0.1, 0.5), (32, 21, 2, 0, 0), (33, 23, 1, 0.1, 0.5), (34, 21, 3, 0.1, 0.5);
        INSERT INTO Z_1KEYWORDS VALUES (11, 1), (11, 2), (12, 1), (13, 1);
        """

    /// Leaves the changes in the write-ahead log, as Photos does while it's
    /// open. The connection has to stay open for that.
    private func library(_ sql: String) throws -> (url: URL, connection: OpaquePointer) {
        let library = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).photoslibrary")
        let folder = library.appending(path: "database")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var connection: OpaquePointer?
        let opened = sqlite3_open(folder.appending(path: "Photos.sqlite").path, &connection)
        #expect(opened == SQLITE_OK)
        #expect(sqlite3_exec(connection, "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;" + sql, nil, nil, nil) == SQLITE_OK)
        let version = try PropertyListSerialization.data(fromPropertyList: ["PLModelVersion": 270_008_501], format: .binary, options: 0)
        let hex = version.map { String(format: "%02x", $0) }.joined()
        #expect(sqlite3_exec(connection, "INSERT INTO Z_METADATA VALUES (x'\(hex)')", nil, nil, nil) == SQLITE_OK)
        return (library, try #require(connection))
    }

    @Test func countsWhatTheLibraryHolds() async throws {
        let (url, connection) = try library(Self.tables)
        defer {
            sqlite3_close(connection)
            try? FileManager.default.removeItem(at: url)
        }
        let section = await DatabaseCheck.run(library: url, uuids: ["B", "X"]) { _ in }
        #expect(section.lines == [
            "Database: copied", "Write-ahead log: copied", "Check of the copy: sound", "Model version: 270008501",
            "Photos and videos, not deleted: 2", "Hidden: 1", "People with a name: 1", "Faces of people with a name: 2",
            "Of those, with a position and size: 1", "Photos with a named person: 2", "With a title: 1", "With a time zone: 1", "With a caption: 1", "With a caption, on scanned photos: 0",
            "Keywords on photos, all together: 3", "Keywords on photos, all together, on scanned photos: 1",
            "Photos from the scan that are in the database: 1 of 2",
        ])
        #expect(!section.text.contains("Secret"))
    }

    @Test func saysWhatItCannotRead() async throws {
        let (url, connection) = try library("CREATE TABLE Z_METADATA (Z_PLIST BLOB); CREATE TABLE ZASSET (Z_PK INTEGER, ZUUID TEXT, ZTRASHEDSTATE INTEGER, ZHIDDEN INTEGER);")
        defer {
            sqlite3_close(connection)
            try? FileManager.default.removeItem(at: url)
        }
        let section = await DatabaseCheck.run(library: url, uuids: nil) { _ in }
        #expect(section.lines.contains("Photos and videos, not deleted: 0"))
        #expect(section.lines.contains("People with a name: not readable, SQLite 1"))
        #expect(section.lines.contains("Keywords: no table found"))
    }

    @Test func reportsAMissingLibraryWithoutItsPath() async {
        let section = await DatabaseCheck.run(library: URL(fileURLWithPath: "/nowhere/Secret.photoslibrary"), uuids: nil) { _ in }
        #expect(section.lines.count == 1)
        #expect(section.lines.first?.hasPrefix("Copying failed: NSCocoaErrorDomain") == true)
        #expect(!section.text.contains("Secret"))
    }
}
