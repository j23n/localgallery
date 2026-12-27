import Foundation
import GalleryModel

/// A town or a country with the photos from there.
public struct PhotoPlace: Identifiable, Hashable, Sendable {
    /// `DE` for a country, `DE/1234` for a town. The number is only good as
    /// long as the app runs.
    public let id: String
    public var name: String
    /// In the order they came in, newest first.
    public var photos: [EntityID]
    public var cover: EntityID
}

/// A country with its towns, those with the most photos first.
public struct PhotoCountry: Identifiable, Hashable, Sendable {
    public var place: PhotoPlace
    public var towns: [PhotoPlace]

    public var id: String { place.id }
}

/// The photos of a library by the towns and countries they were taken in.
///
/// A photo belongs to its nearest town. One without a town around, as at sea,
/// is in none.
public struct PhotoPlaces: Equatable, Sendable {
    /// Those with the most photos first.
    public private(set) var countries: [PhotoCountry] = []
    /// Of all countries, those with the most photos first.
    public private(set) var towns: [PhotoPlace] = []
    private var known: [PhotoPlace.ID: PhotoPlace] = [:]

    public init() {}

    /// - Parameters:
    ///   - photos: the ones a grid shows, newest first.
    ///   - unwanted: people who shouldn't be on a cover when there's another photo.
    public init(_ photos: [Photo], unwanted: Set<EntityID> = [], names: (Place) -> TownName? = PlaceNames.shared.town) {
        // By their places in the list, because a photo is large to copy.
        var ofTown: [TownName: [Int]] = [:], ofCountry: [String: (name: String, photos: [Int], towns: [TownName])] = [:]
        for (index, photo) in photos.enumerated() {
            guard let town = photo.place.flatMap(names) else { continue }
            let code = town.countryCode
            if ofTown[town] == nil { ofCountry[code, default: (town.country ?? code, [], [])].towns.append(town) }
            ofTown[town, default: []].append(index)
            ofCountry[code]?.photos.append(index)
        }

        func place(_ id: String, _ name: String, _ found: [Int]) -> PhotoPlace? {
            func isGood(_ index: Int) -> Bool { unwanted.isDisjoint(with: photos[index].people) }
            guard let cover = found.first(where: { photos[$0].isFavorite && isGood($0) }) ?? found.first(where: isGood) ?? found.first else { return nil }
            return PhotoPlace(id: id, name: name, photos: found.map { photos[$0].id }, cover: photos[cover].id)
        }
        for (code, country) in ofCountry {
            guard let all = place(code, country.name, country.photos) else { continue }
            let towns = country.towns.compactMap { place("\(code)/\($0.number)", $0.town, ofTown[$0] ?? []) }
            countries.append(PhotoCountry(place: all, towns: towns.sorted(by: Self.isBefore)))
        }
        countries.sort { Self.isBefore($0.place, $1.place) }
        towns = countries.flatMap(\.towns).sorted(by: Self.isBefore)
        known = Dictionary((countries.map(\.place) + towns).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public subscript(id: PhotoPlace.ID) -> PhotoPlace? { known[id] }

    private static func isBefore(_ a: PhotoPlace, _ b: PhotoPlace) -> Bool {
        (b.photos.count, a.name, a.id) < (a.photos.count, b.name, b.id)
    }
}
