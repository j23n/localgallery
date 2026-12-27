import Foundation

/// Photos of nearly the same thing, taken shortly after each other, that the
/// person hasn't chosen from yet.
public struct SimilarGroup: Identifiable, Hashable, Codable, Sendable {
    /// Oldest first, at least two.
    public var photos: [EntityID]

    /// It stays the same while photos come after the first.
    public var id: EntityID { photos.first ?? "" }

    public init(photos: [EntityID]) { self.photos = photos }
}

/// What the person picks from a group while they look through it.
public struct SimilarChoice: Hashable, Sendable {
    /// The group's photos when it was opened, oldest first.
    public let photos: [EntityID]
    /// Those to keep.
    public private(set) var picked: Set<EntityID>
    /// The one that shows large.
    public var current: EntityID

    /// Favorites are picked from the start. Nil without photos.
    public init?(_ photos: [Photo]) {
        guard let first = photos.first else { return nil }
        self.photos = photos.map(\.id)
        picked = Set(photos.filter(\.isFavorite).map(\.id))
        current = first.id
    }

    public var place: Int { photos.firstIndex(of: current) ?? 0 }
    public var isPicked: Bool { picked.contains(current) }
    public var keep: [EntityID] { photos.filter(picked.contains) }
    public var trash: [EntityID] { photos.filter { !picked.contains($0) } }

    /// The photos next to the current one, to load them early.
    public var neighbors: [EntityID] { [place + 1, place - 1, place + 2].filter(photos.indices.contains).map { photos[$0] } }

    /// Picks the current photo, or takes it out again.
    public mutating func toggle() { if picked.remove(current) == nil { picked.insert(current) } }

    /// Goes some photos further, if there are that many.
    public mutating func move(_ step: Int) { if photos.indices.contains(place + step) { current = photos[place + step] } }
}
