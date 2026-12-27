import Crypto
import Foundation

/// A file next to the library in parts that are sealed one by one, so that
/// several can be sealed or opened at the same time. Only this device has the
/// key. It doesn't sync and isn't in a backup.
struct SealedFile: Sendable {
    private struct Content: Codable {
        /// Another one for each time it's written.
        var id: String
        var parts: [Data]
    }

    private let content: Content
    private let kind: String
    private let key: SymmetricKey

    var count: Int { content.parts.count }

    /// Nil when there's none, or it isn't a whole one.
    /// - Parameter kind: what's in it, so that no other file can take its place.
    init?(reading file: URL, kind: String, key: SymmetricKey) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe), let content = try? CompactCoding.decode(Content.self, from: data) else { return nil }
        (self.content, self.kind, self.key) = (content, kind, key)
    }

    func part(_ index: Int) throws -> Data {
        guard content.parts.indices.contains(index) else { throw CompactCoding.Mismatch() }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: content.parts[index]), using: key, authenticating: Self.name(kind, content.id, index, count))
    }

    static func write(to file: URL, kind: String, key: SymmetricKey, count: Int, part: @escaping @Sendable (Int) throws -> Data) async throws {
        let id = UUID().uuidString
        let parts = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for index in 0..<count {
                group.addTask {
                    try Task.checkCancellation()
                    let nonce = AES.GCM.Nonce(), box = try AES.GCM.seal(part(index), using: key, nonce: nonce, authenticating: name(kind, id, index, count))
                    return (index, Data(nonce) + box.ciphertext + box.tag)
                }
            }
            var all = [Data](repeating: Data(), count: count)
            for try await (index, data) in group { all[index] = data }
            return all
        }
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        try CompactCoding.encode(Content(id: id, parts: parts)).write(to: file, options: options)
        #if canImport(Darwin)
        var values = URLResourceValues(), file = file
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
        #endif
    }

    /// Says which part of which file it is, so that none can take the place of
    /// another.
    private static func name(_ kind: String, _ id: String, _ index: Int, _ count: Int) -> Data { Data("localgallery/\(kind)/\(id)/\(index)/\(count)".utf8) }
}
