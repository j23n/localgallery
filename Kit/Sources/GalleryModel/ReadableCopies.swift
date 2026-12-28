import Foundation

/// Folders for files that aren't encrypted, such as those for another app to
/// read. Whoever makes one deletes it. The next starts delete those that stayed
/// because the app was gone before.
public enum ReadableCopies {
    static let prefix = "LocalGallery-"

    /// The name says what it's for.
    public static func newFolder(_ use: String? = nil, in place: URL = FileManager.default.temporaryDirectory) -> URL {
        place.appendingPathComponent(prefix + (use.map { $0 + "-" } ?? "") + UUID().uuidString)
    }

    /// Deletes the folders that got nothing new for a day. Another app may still
    /// read from a newer one, or the app may run twice on a Mac.
    public static func deleteOld(in place: URL = FileManager.default.temporaryDirectory, now: Date = .now) {
        let manager = FileManager.default
        for name in (try? manager.contentsOfDirectory(atPath: place.path)) ?? [] where name.hasPrefix(prefix) {
            let old = place.appendingPathComponent(name)
            let date = try? manager.attributesOfItem(atPath: old.path)[.modificationDate] as? Date
            if let date, now.timeIntervalSince(date) > 86_400 { try? manager.removeItem(at: old) }
        }
    }
}
