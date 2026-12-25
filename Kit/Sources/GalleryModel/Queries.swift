import Foundation

/// A month of photos in the grid.
public struct PhotoMonth: Identifiable, Hashable, Sendable {
    /// Such as `2026-10`.
    public let id: String
    public var year: Int
    public var month: Int
    public var photos: [Photo]
}

extension Array where Element == Photo {
    /// What a grid shows: no hidden or trashed photos, and only the picked
    /// frames of a burst.
    public var browsable: [Photo] { filter(\.isBrowsable) }

    /// Months in the photos' order. A photo counts to the month it was taken
    /// in at its own place.
    public func byMonth() -> [PhotoMonth] {
        var months: [PhotoMonth] = []
        var places: [String: Int] = [:]
        var calendar = Calendar(identifier: .gregorian)
        for photo in self {
            calendar.timeZone = photo.taken?.timeZone ?? .current
            let parts = calendar.dateComponents([.year, .month], from: photo.sortDate)
            let year = parts.year ?? 0
            let month = parts.month ?? 1
            let id = "\(year)-\(month < 10 ? "0" : "")\(month)"
            if let place = places[id] {
                months[place].photos.append(photo)
            } else {
                places[id] = months.count
                months.append(PhotoMonth(id: id, year: year, month: month, photos: [photo]))
            }
        }
        return months
    }
}

extension LibraryState {
    /// The albums and folders in a folder, or at the top for nil, in their order.
    public func albums(in parent: EntityID?) -> [Album] {
        albums.filter { $0.parent == parent }.sorted(by: Album.isInOrder)
    }

    /// How many photos each album shows. Folders are missing.
    /// - Parameter photos: all photos by ID.
    public func countsOfAlbums(_ photos: [EntityID: Photo]) -> [EntityID: Int] {
        let counts = albums.filter { $0.kind == .album }.map { album in
            (album.id, album.photos.count { photos[$0]?.isBrowsable ?? false })
        }
        return Dictionary(counts, uniquingKeysWith: { first, _ in first })
    }

    /// The albums without the folders, the one with the newest photo first.
    /// - Parameter photos: all photos by ID.
    public func albumsByNewest(_ photos: [EntityID: Photo]) -> [Album] {
        // Once for each album: a sort compares each of them many times.
        let dated = albums.filter { $0.kind == .album }.map { album in
            (album: album, newest: album.photos.compactMap { photos[$0]?.sortDate }.max() ?? .distantPast)
        }
        return dated.sorted { $0.newest > $1.newest }.map(\.album)
    }

    /// Whether the album is `folder` itself or somewhere below it. Two devices
    /// can move two folders into each other, so it stops at a circle.
    public func isAlbum(_ id: EntityID, inside folder: EntityID) -> Bool {
        var seen: Set<EntityID> = []
        var next: EntityID? = id
        while let current = next, seen.insert(current).inserted {
            if current == folder { return true }
            next = albums.first { $0.id == current }?.parent
        }
        return false
    }
}

extension Review {
    /// The photo it's about, if it's about one.
    public var photo: EntityID? {
        switch question {
        case .edits(let photo, _, _), .details(let photo, _), .deleted(let photo, _, _, _): photo
        case .deletedAlbum, .personName, .samePerson: nil
        }
    }

    /// The album or folder it's about, if it's about one.
    public var album: EntityID? {
        if case .deletedAlbum(let album, _, _) = question { album } else { nil }
    }
}

extension Photo {
    /// Whether a grid shows it.
    public var isBrowsable: Bool { !isHidden && trashed == nil && isPick }

    /// The same photo under another ID.
    public func copy(id: EntityID) -> Photo {
        Photo(
            id: id, name: name, kind: kind, width: width, height: height, duration: duration, camera: camera,
            originalBytes: originalBytes, added: added, taken: taken, place: place, caption: caption,
            isFavorite: isFavorite, isHidden: isHidden, trashed: trashed, tags: tags, foundTags: foundTags,
            people: people, faces: faces,
            edits: edits, shownEdit: shownEdit, burst: burst, isPick: isPick, isLive: isLive, hasRaw: hasRaw,
            onDevice: onDevice)
    }

    /// Whether it has the tag or one below it, such as `Nature/Lake` for `Nature`.
    public func hasTag(_ tag: String) -> Bool { tags.contains { $0 == tag || $0.hasPrefix(tag + "/") } }

    /// Whether a search finds it by its name, caption, tags, people or place. Each word has to be somewhere.
    public func matches(
        _ query: String, people names: [EntityID: String], placeName: (Place) -> String? = { _ in nil }
    ) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let texts = [name, caption] + people.compactMap { names[$0] } + [place.flatMap(placeName)].compactMap { $0 }
        // Only from the start of a word, or `car` would find every scarf.
        let tagWords = tags.flatMap { $0.split { $0 == "/" || $0.isWhitespace } }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return words.allSatisfy { word in
            texts.contains { $0.range(of: word, options: options) != nil }
                || tagWords.contains { $0.range(of: word, options: options.union(.anchored)) != nil }
        }
    }
}
