import CryptoKit
import Foundation

/// What a check found. It holds counts, sizes, times and error codes, and
/// never a name, a caption, a place, a path or an identifier.
struct Section: Sendable, Equatable {
    var title: String
    var lines: [String] = []

    mutating func add(_ label: String, _ value: String) { lines.append("\(label): \(value)") }
    mutating func add(_ label: String, _ count: Int) { add(label, count.formatted(.number.grouping(.never))) }
    var text: String { ([title] + lines.map { "  " + $0 }).joined(separator: "\n") }
}

enum Describe {
    /// The domain and code alone: a message may hold a file's name.
    static func error(_ error: any Error) -> String {
        let error = error as NSError
        var text = "\(error.domain) \(error.code)"
        if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError { text += " (\(cause.domain) \(cause.code))" }
        return text
    }

    static func bytes(_ count: Int64) -> String { String(format: "%.2f GB", Double(count) / 1e9) }
    static func seconds(_ duration: Duration) -> String { String(format: "%.1f s", duration / .seconds(1)) }
}

/// Stands for an identifier or a file, so that two devices can compare them
/// without showing them.
enum Digest {
    static func of(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}
