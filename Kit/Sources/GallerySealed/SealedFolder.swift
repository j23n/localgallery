import Crypto
import Foundation

/// A folder of files that are sealed with one key, which isn't one of the
/// library's.
public struct SealedFolder: Sendable {
    public struct Damaged: Error {}

    /// How much of a large file is in memory at once. The system stops an
    /// extension for the Files app that uses more than some 20 MB.
    static let part = 1 << 20

    private let folder: URL
    private let key: SymmetricKey

    /// - Parameter key: 32 random bytes, such as from `SealedKey`.
    public init(_ folder: URL, key: Data) {
        self.folder = folder
        self.key = SymmetricKey(data: key)
    }

    /// Makes the folder.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
            // A backup doesn't have the key.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = folder
            try folder.setResourceValues(values)
        #endif
    }

    /// A name for a file. It says nothing without the key.
    public func name(for text: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key).prefix(16).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    public func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

    public func removeAll(except names: Set<String>) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !names.contains(name) {
            try FileManager.default.removeItem(at: url(name))
        }
    }

    /// Deletes the folder with everything in it.
    public static func clear(_ folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Small files

    /// Each file is sealed with its name, so one can't take the place of another.
    public func write(_ data: Data, as name: String) throws {
        #if os(iOS)
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
            let options: Data.WritingOptions = .atomic
        #endif
        try seal(data, with: name).write(to: url(name), options: options)
    }

    public func read(_ name: String) throws -> Data { try open(Data(contentsOf: url(name)), with: name) }

    // MARK: Large files

    /// Seals a copy of a file, in parts. The copy is there whole or not at all.
    /// - Returns: how many bytes the file has, which `copy(_:bytes:to:)` needs.
    public func write(contentsOf file: URL, as name: String) throws -> Int64 {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        let bytes = Int64(try reader.seekToEnd())
        try reader.seek(toOffset: 0)
        let new = url(name + ".new")
        try make(new)
        do {
            let writer = try FileHandle(forWritingTo: new)
            defer { try? writer.close() }
            for (index, size) in Self.parts(of: bytes).enumerated() {
                try Self.drained {
                    let part = try Self.read(size, from: reader)
                    try writer.write(contentsOf: seal(part, with: Self.label(name, index, bytes)))
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: new)
            throw error
        }
        if has(name) { try FileManager.default.removeItem(at: url(name)) }
        try FileManager.default.moveItem(at: new, to: url(name))
        return bytes
    }

    /// Opens a large file into a readable one, in parts. There's no file when it throws.
    /// - Parameters:
    ///   - bytes: what `write(contentsOf:as:)` returned.
    ///   - goesOn: stops it when it returns false.
    public func copy(_ name: String, bytes: Int64, to file: URL, while goesOn: () -> Bool = { true }) throws {
        let reader = try FileHandle(forReadingFrom: url(name))
        defer { try? reader.close() }
        try make(file)
        do {
            let writer = try FileHandle(forWritingTo: file)
            defer { try? writer.close() }
            for (index, size) in Self.parts(of: bytes).enumerated() {
                guard goesOn() else { throw CancellationError() }
                try Self.drained {
                    let box = try Self.read(size + Self.overhead, from: reader)
                    try writer.write(contentsOf: open(box, with: Self.label(name, index, bytes)))
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The nonce before a part, and the tag after it.
    private static let overhead = 12 + 16

    private static func parts(of bytes: Int64) -> [Int] {
        stride(from: 0, to: bytes, by: part).map { Int(min(Int64(part), bytes - $0)) }
    }

    /// Binds a part to its place in a file of this length.
    private static func label(_ name: String, _ index: Int, _ bytes: Int64) -> String { "\(name) \(index) \(bytes)" }

    private static func read(_ count: Int, from file: FileHandle) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let more = try file.read(upToCount: count - data.count), !more.isEmpty else { throw Damaged() }
            data.append(more)
        }
        return data
    }

    private func make(_ file: URL) throws {
        #if os(iOS)
            let protection = FileProtectionType.completeUntilFirstUserAuthentication
            let attributes: [FileAttributeKey: Any]? = [.protectionKey: protection]
        #else
            let attributes: [FileAttributeKey: Any]? = nil
        #endif
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Or the parts stay in memory until the end.
    private static func drained(_ work: () throws -> Void) throws {
        #if canImport(Darwin)
            try autoreleasepool(invoking: work)
        #else
            try work()
        #endif
    }

    // MARK: Sealing

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    private func seal(_ data: Data, with label: String) throws -> Data {
        let nonce = AES.GCM.Nonce()
        let box = try AES.GCM.seal(data, using: key, nonce: nonce, authenticating: Data(label.utf8))
        return Data(nonce) + box.ciphertext + box.tag
    }

    private func open(_ data: Data, with label: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(label.utf8))
    }
}
