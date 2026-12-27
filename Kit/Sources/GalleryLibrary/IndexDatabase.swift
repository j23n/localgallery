import Foundation
#if canImport(SQLCipher)
import SQLCipher
#else
import CCipher
#endif

/// A file for what this device can work out again, encrypted by SQLCipher. One
/// actor uses it.
final class IndexDatabase {
    enum Value {
        case text(String), blob(Data), number(Int)
    }

    /// SQLite failed: the disk is full, or the file is damaged or from another
    /// library.
    struct Failure: Error {
        var code: Int32
    }

    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private var isWriting = false
    /// The destructor that makes SQLite copy what it's given.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// - Parameters:
    ///   - file: nil for one in memory, which ends with this.
    ///   - key: 32 bytes. Not used in memory.
    init(_ file: URL?, key: Data) throws {
        do {
            try check(sqlite3_open_v2(file?.path ?? ":memory:", &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil))
            guard file != nil else { return }
            try check(sqlite3_exec(handle, "PRAGMA key = \"x'\(key.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined())'\"", nil, nil, nil))
            // SQLite without encryption ignores the key and says nothing.
            // Better no file than one that anyone can read.
            var isEncrypted = false
            try run("PRAGMA cipher_version") { row in isEncrypted = !row.text(0).isEmpty }
            guard isEncrypted else { throw Failure(code: SQLITE_MISUSE) }
            try run("SELECT count(*) FROM sqlite_master") { _ in }
            try run("PRAGMA journal_mode = WAL") { _ in }
            // After a power cut it may lack the last changes, but it's whole.
            try run("PRAGMA synchronous = NORMAL")
            // What the person erased leaves nothing behind.
            try run("PRAGMA secure_delete = ON") { _ in }
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func close() {
        for statement in statements.values { sqlite3_finalize(statement) }
        statements = [:]
        sqlite3_close_v2(handle)
        handle = nil
    }

    // MARK: Reading

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        func number(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
        func blob(_ column: Int32) -> Data {
            sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, column))) } ?? Data()
        }
    }

    /// Runs a statement and hands over each row.
    func run(_ sql: String, _ values: [Value] = [], row: (Row) throws -> Void = { _ in }) throws {
        let statement = try prepare(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case .text(let text): try check(sqlite3_bind_text(statement, place, text, -1, Self.transient))
            case .number(let number): try check(sqlite3_bind_int64(statement, place, Int64(number)))
            case .blob(let data) where data.isEmpty: try check(sqlite3_bind_zeroblob(statement, place, 0))
            case .blob(let data): try check(data.withUnsafeBytes { sqlite3_bind_blob64(statement, place, $0.baseAddress, UInt64($0.count), Self.transient) })
            }
        }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW else { throw Failure(code: status) }
            try row(Row(statement: statement))
        }
    }

    // MARK: Writing

    /// Changes something. It's only in the file after ``commit()``, together
    /// with everything since the last one.
    func write(_ sql: String, _ values: [Value] = []) throws {
        if !isWriting {
            try run("BEGIN IMMEDIATE")
            isWriting = true
        }
        try run(sql, values)
    }

    func commit() throws {
        guard isWriting else { return }
        try run("COMMIT")
        isWriting = false
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let known = statements[sql] { return known }
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        guard let statement else { throw Failure(code: SQLITE_MISUSE) }
        statements[sql] = statement
        return statement
    }

    private func check(_ status: Int32) throws { guard status == SQLITE_OK else { throw Failure(code: status) } }
}
