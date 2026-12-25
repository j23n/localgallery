import Foundation
import GalleryModel

/// A photo or video in one folder of the Files app.
public struct FilesItem: Identifiable, Codable, Hashable, Sendable {
    /// The folder and the photo. A photo in two folders is two items.
    public let id: String
    public var folder: FilesFolder
    /// The file's name, which no other in the folder has.
    public var name: String
    /// The file's name in the library, which other photos may have too.
    var ownName: String
    public var bytes: Int64
    public var date: Date
    /// The names of the file and its small picture in the `FilesStore`.
    /// Another version of the photo has another one.
    public var file: String
    public var picture: String
    /// The version of the content that this item came or changed with.
    var version: Int
}

/// What the Files app knows of the library. The app writes it, because the
/// extension can't open the library.
public struct FilesContent: Codable, Hashable, Sendable {
    struct Gone: Codable, Hashable, Sendable {
        var id: String
        var version: Int
    }

    /// Items that are gone are kept this long, in number of items.
    static let mostGone = 1000

    /// Of this series of versions. After the switch was off, another one starts.
    var series = UUID()
    var version = 0
    /// Changes before this one aren't known anymore.
    var oldest = 0
    public internal(set) var items: [FilesItem] = []
    var gone: [Gone] = []

    /// How much room the files take. One in two folders is there once.
    public var bytes: Int64 {
        Dictionary(items.map { ($0.file, $0.bytes) }, uniquingKeysWith: { first, _ in first }).values.reduce(0, +)
    }

    public func item(_ id: String) -> FilesItem? { items.first { $0.id == id } }

    /// The items of a folder, or all, in parts.
    /// - Parameter last: the last item of the part before.
    public func items(in folder: FilesFolder?, after last: String?, most: Int) -> [FilesItem] {
        let rest = items.filter { (folder == nil || $0.folder == folder) && $0.id > last ?? "" }
        return Array(rest.sorted { $0.id < $1.id }.prefix(most))
    }

    /// A mark for what's here now, to ask for the changes since.
    public var anchor: String { "\(series.uuidString) \(version)" }

    /// Nil when that isn't known. Then everything has to be read again.
    public func changes(since anchor: String) -> (changed: [FilesItem], gone: [String])? {
        let parts = anchor.split(separator: " ")
        guard parts.count == 2, parts[0] == series.uuidString, let since = Int(parts[1]), since >= oldest,
            since <= version
        else { return nil }
        return (items.filter { $0.version > since }, gone.filter { $0.version > since }.map(\.id))
    }

    /// Puts other items in place of these. Returns whether anything is different.
    mutating func replace(with new: [FilesItem]) -> Bool {
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let next = version + 1
        let new = new.map { item in
            var item = item
            item.version = old[item.id]?.version ?? next
            if let before = old[item.id], before != item { item.version = next }
            return item
        }
        guard new != items else { return false }
        let ids = Set(new.map(\.id))
        gone.removeAll { ids.contains($0.id) }
        gone += items.filter { !ids.contains($0.id) }.map { Gone(id: $0.id, version: next) }
        if gone.count > Self.mostGone {
            let forgotten = gone.prefix(gone.count - Self.mostGone)
            oldest = max(oldest, forgotten.map(\.version).max() ?? 0)
            gone.removeFirst(forgotten.count)
        }
        items = new
        version = next
        return true
    }
}
