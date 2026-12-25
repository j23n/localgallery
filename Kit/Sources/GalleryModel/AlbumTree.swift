/// An album or a folder, with what's in it.
public struct AlbumNode: Identifiable, Hashable, Sendable {
    public var album: Album
    /// Empty for an album.
    public var children: [AlbumNode]

    public var id: EntityID { album.id }
}

/// Where an album or a folder goes: into a folder, or to the top for nil.
public struct AlbumSpot: Hashable, Sendable {
    public var parent: EntityID?
    /// The neighbor that comes after it, or nil for the end.
    public var before: EntityID?

    public init(parent: EntityID? = nil, before: EntityID? = nil) {
        self.parent = parent
        self.before = before
    }
}

/// The part of a row in the tree that something is dropped on.
public enum RowPart: Hashable, Sendable {
    case top, middle, bottom

    /// The edges of a folder's row are narrow, because most of it means into
    /// the folder. An album has no middle.
    public init(y: Double, height: Double, isFolder: Bool) {
        let edge = isFolder ? 0.25 : 0.5
        self = y < height * edge ? .top : y >= height * (1 - edge) ? .bottom : .middle
    }
}

extension LibraryState {
    /// All albums and folders as a tree, in their order.
    public func albumTree() -> [AlbumNode] {
        let children = Dictionary(grouping: albums, by: \.parent).mapValues { $0.sorted(by: Album.isInOrder) }
        // Folders in a circle have no way from the top, so this ends.
        func nodes(in parent: EntityID?) -> [AlbumNode] {
            (children[parent] ?? []).map { album in
                AlbumNode(album: album, children: album.kind == .folder ? nodes(in: album.id) : [])
            }
        }
        return nodes(in: nil)
    }

    /// The photos of all albums in each folder, also of those in folders in it.
    /// Each photo is there once, and folders without photos are missing.
    /// - Parameter grid: the photos to show. The result has their order.
    public func photosOfFolders(_ grid: [Photo]) -> [EntityID: [Photo]] {
        let parents = Dictionary(albums.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        let places = Dictionary(zip(grid.map(\.id), grid.indices), uniquingKeysWith: { first, _ in first })
        var found: [EntityID: Set<Int>] = [:]
        for album in albums where album.kind == .album {
            let photos = album.photos.compactMap { places[$0] }
            // Two devices can move two folders into each other, so it stops at a circle.
            var seen: Set<EntityID> = [], next = album.parent
            while let folder = next, seen.insert(folder).inserted {
                found[folder, default: []].formUnion(photos)
                next = parents[folder] ?? nil
            }
        }
        return found.filter { !$0.value.isEmpty }.mapValues { $0.sorted().map { grid[$0] } }
    }

    /// Where something goes that's dropped on a row of the tree, or nil when
    /// it can't go there or is there already.
    /// - Parameter isOpen: whether the row is a folder that shows what's in it.
    public func spot(for id: EntityID, on row: EntityID, _ part: RowPart, isOpen: Bool = false) -> AlbumSpot? {
        guard row != id, let target = albums.first(where: { $0.id == row }) else { return nil }
        func first(in parent: EntityID?, after: EntityID? = nil) -> EntityID? {
            let siblings = albums(in: parent).map(\.id).filter { $0 != id }
            guard let after else { return siblings.first }
            return siblings.firstIndex(of: after).flatMap { siblings.dropFirst($0 + 1).first }
        }
        let spot =
            switch part {
            case .top: AlbumSpot(parent: target.parent, before: row)
            case .middle where target.kind == .folder: AlbumSpot(parent: row)
            // Below an open folder's row is what's in the folder.
            case .bottom where target.kind == .folder && isOpen: AlbumSpot(parent: row, before: first(in: row))
            case .middle, .bottom: AlbumSpot(parent: target.parent, before: first(in: target.parent, after: row))
            }
        return canMove(id, to: spot) ? spot : nil
    }

    /// Whether moving it there changes something and doesn't put a folder into itself.
    public func canMove(_ id: EntityID, to spot: AlbumSpot) -> Bool {
        guard let album = albums.first(where: { $0.id == id }) else { return false }
        if let parent = spot.parent, isAlbum(parent, inside: id) { return false }
        guard album.parent == spot.parent else { return true }
        let siblings = albums(in: spot.parent).map(\.id)
        guard let place = siblings.firstIndex(of: id) else { return true }
        return siblings.dropFirst(place + 1).first != spot.before
    }
}

extension Album {
    /// How neighbors are sorted. Two devices can give two of them the same order.
    public static func isInOrder(_ a: Album, _ b: Album) -> Bool { (a.order, a.name, a.id) < (b.order, b.name, b.id) }

    /// New orders that put albums before a neighbor, or at the end for nil.
    /// Few others change, so that moves on two devices go together.
    ///
    /// - Parameters:
    ///   - ids: the albums to place, in the order they get.
    ///   - siblings: what's in the folder. The placed albums may be among them.
    /// - Returns: the orders that are new, by album.
    public static func orders(placing ids: [EntityID], before next: EntityID?, among siblings: [Album]) -> [EntityID: String] {
        let others = siblings.filter { !ids.contains($0.id) }.sorted(by: isInOrder)
        let place = others.firstIndex { $0.id == next } ?? others.count
        var result: [EntityID: String] = [:], last = place > 0 ? others[place - 1].order : ""
        let limit = place < others.count ? others[place].order : nil
        for id in ids {
            last = order(between: last, and: limit) ?? last + "n"
            result[id] = last
        }
        // Without room between two, those behind move on.
        for other in others[place...] {
            guard other.order <= last else { break }
            last += "n"
            result[other.id] = last
        }
        return result
    }

    /// A text that sorts between two others, or nil when there's none to find.
    static func order(between low: String, and high: String?) -> String? {
        guard let high else { return low + "n" }
        guard low < high else { return nil }
        guard high.hasPrefix(low) else { return low + "n" }
        let lowest = UInt8(ascii: "!")
        var result = low
        for byte in high.utf8.dropFirst(low.utf8.count) {
            guard byte >= lowest, byte < 0x7F else { return nil }
            let middle = lowest + (byte - lowest) / 2
            result.unicodeScalars.append(Unicode.Scalar(middle))
            // Nothing sorts below the lowest one, so the next one has to.
            if middle > lowest { return result }
            if byte > lowest { return result + "n" }
        }
        return nil
    }
}
