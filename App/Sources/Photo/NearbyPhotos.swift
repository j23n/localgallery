import GalleryModel

/// The part of a long row of photos that the pager holds.
///
/// Tens of thousands of photos side by side are so wide that places in the row
/// aren't exact anymore, and the pager can stop at the wrong photo.
struct NearbyPhotos: Equatable {
    /// How many photos the pager holds on each side.
    static let reach = 1000
    /// With fewer than this left on a side, the pager needs another part.
    static let margin = 100

    private var center: EntityID
    /// Where the center was, for when it's gone. Not known when a photo opens.
    private var place: Int?

    var isPlaced: Bool { place != nil }

    init(around center: EntityID) { self.center = center }

    func part(of photos: [Photo]) -> ArraySlice<Photo> {
        guard photos.count > 2 * Self.reach else { return photos[...] }
        let middle = photos.firstIndex { $0.id == center } ?? min(place ?? 0, photos.count - 1)
        return photos[max(0, middle - Self.reach)..<min(photos.count, middle + Self.reach + 1)]
    }

    /// Moves on when the open photo comes close to an end that isn't the row's.
    mutating func follow(_ current: EntityID?, in photos: [Photo]) {
        guard let now = photos.firstIndex(where: { $0.id == current }) else { return }
        let part = part(of: photos), middle = photos.firstIndex { $0.id == center }
        let isNearStart = part.startIndex > 0 && now < part.startIndex + Self.margin
        let isNearEnd = part.endIndex < photos.count && now >= part.endIndex - Self.margin
        if let middle, !isNearStart, !isNearEnd {
            place = middle
        } else {
            center = photos[now].id
            place = now
        }
    }
}
