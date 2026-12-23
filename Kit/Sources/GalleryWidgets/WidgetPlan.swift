import Foundation
import GalleryModel

/// What the widgets should get from the library as it is now.
public struct WidgetPlan: Hashable, Sendable {
    /// How many photos each choice gets: one for each hour of a day.
    public static let photosPerChoice = 24

    public var choices: [WidgetChoice]
    public var photos: [WidgetChoice.ID: [Photo]]
    /// By `WidgetMemory.day`; nil when no widget shows them.
    public var memories: [String: [Memory]]?

    /// - Parameters:
    ///   - wanted: the choices that are on a widget now. Only their photos
    ///     leave the library.
    ///   - memories: those of the next days, by `WidgetMemory.day`, when a
    ///     widget shows them.
    ///   - day: every day has its own photos.
    public init(
        _ state: LibraryState, wanted: Set<WidgetChoice.ID>, memories: [String: [Memory]]? = nil, day: Date,
        calendar: Calendar = .current
    ) {
        self.memories = memories
        let hidden = Set(state.people.filter(\.isHidden).map(\.id))
        // A picture that's still on its way comes with a later plan.
        let grid = state.photos.browsable.filter { photo in
            photo.kind == .image && photo.widgetSize != nil && !photo.people.contains(where: hidden.contains)
        }
        choices = Self.choices(state)
        let known = Set(choices.map(\.id))
        let seed = WidgetMemory.day(day, calendar: calendar)
        photos = [:]
        for id in wanted.intersection(known) {
            photos[id] = Self.pick(Self.photos(of: id, in: grid, albums: state.albums), seed: "\(seed) \(id) ")
        }
    }

    private static func choices(_ state: LibraryState) -> [WidgetChoice] {
        var result = [WidgetChoice.all, .favorites]
        func add(_ folder: Album?, path: [String]) {
            // Two devices can move two folders into each other, so it stops somewhere.
            guard path.count < 8 else { return }
            for album in state.albums(in: folder?.id) {
                switch album.kind {
                case .album: result.append(WidgetChoice(id: album.id, name: album.name, path: text(path)))
                case .folder: add(album, path: path + [album.name])
                }
            }
        }
        add(nil, path: [])
        result += state.people.filter { !$0.isHidden && !$0.name.isEmpty }
            .sorted { ($0.isFeatured ? 0 : 1, $0.name, $0.id) < ($1.isFeatured ? 0 : 1, $1.name, $1.id) }
            .map { WidgetChoice(id: $0.id, name: $0.name) }
        result += tags(state.photos.browsable).map { tag in
            let parts = tag.split(separator: "/").map(String.init)
            return WidgetChoice(id: WidgetChoice.tagID(tag), name: parts.last ?? tag, path: text(parts.dropLast()))
        }
        return result
    }

    private static func text(_ path: some Collection<String>) -> String? {
        path.isEmpty ? nil : path.joined(separator: " / ")
    }

    /// Every tag and those above it: `Nature` too for `Nature/Lake`.
    private static func tags(_ photos: [Photo]) -> [String] {
        var all: Set<String> = []
        for tag in Set(photos.flatMap(\.tags)) {
            let parts = tag.split(separator: "/")
            for count in parts.indices { all.insert(parts[...count].joined(separator: "/")) }
        }
        return all.sorted()
    }

    private static func photos(of id: WidgetChoice.ID, in grid: [Photo], albums: [Album]) -> [Photo] {
        switch WidgetChoice.kind(of: id) {
        case .all: return grid
        case .favorites: return grid.filter(\.isFavorite)
        case .album:
            let photos = Set(albums.first { $0.id == id }?.photos ?? [])
            return grid.filter { photos.contains($0.id) }
        case .person: return grid.filter { $0.people.contains(id) }
        case .tag:
            guard let tag = WidgetChoice.tag(of: id) else { return [] }
            return grid.filter { $0.hasTag(tag) }
        }
    }

    /// Photos at random. A photo that's added or deleted leaves the others in
    /// place, so their pictures needn't be made again.
    private static func pick(_ photos: [Photo], seed: String) -> [Photo] {
        photos.map { (rank: hash(seed + $0.id), photo: $0) }
            .sorted { ($0.rank, $0.photo.id) < ($1.rank, $1.photo.id) }
            .prefix(photosPerChoice).map(\.photo)
    }

    /// FNV-1a with SplitMix64's last step. Swift's own hashes change with each launch.
    private static func hash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        hash = (hash ^ (hash >> 30)) &* 0xbf58_476d_1ce4_e5b9
        hash = (hash ^ (hash >> 27)) &* 0x94d0_49bb_1331_11eb
        return hash ^ (hash >> 31)
    }
}

extension Photo {
    /// The largest picture for a widget that needs no download. A device that
    /// frees up space keeps only the thumbnail.
    public var widgetSize: PictureSize? {
        onDevice.contains(.preview) ? .preview : onDevice.contains(.thumb) ? .thumb : nil
    }
}
