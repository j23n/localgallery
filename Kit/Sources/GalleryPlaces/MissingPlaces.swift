import Foundation
import GalleryModel

/// The photos of a library that don't say where they were taken, and what the
/// others tell about it.
///
/// Photos that were taken without a longer pause are one ``Group``, and most of
/// those are in one area. A camera without GPS is often next to a phone that has
/// it, so each photo gets the place of one that was taken around the same time,
/// as a suggestion. When that was nearly the same time, the photo is in
/// ``certain``. Nothing has a place before the person confirms it.
public struct MissingPlaces: Equatable, Sendable {
    /// Photos that were taken around the same time, probably in one area.
    public struct Group: Identifiable, Hashable, Sendable {
        /// In the order they were taken.
        public var days: [Day]
        /// The album that most of them are in.
        public var album: EntityID?
        public var suggestion: Suggestion?

        public var id: EntityID { days.first?.photos.first ?? "" }
        public var photos: [EntityID] { days.flatMap(\.photos) }
        public var count: Int { days.reduce(0) { $0 + $1.photos.count } }
        /// Nil when nobody knows when they were taken.
        public var dates: PhotoDates? {
            guard let first = days.first?.day, let last = days.last?.day else { return nil }
            return PhotoDates(first, last)
        }
    }

    public struct Day: Hashable, Sendable {
        /// Nil for photos without a date.
        public var day: PhotoDay?
        public var photos: [EntityID]
    }

    public struct Suggestion: Hashable, Sendable {
        /// Where most of the photos were.
        public var place: Place
        /// One place for each other town where a good part of them were.
        public var others: [Place] = []
        /// The strongest first. Empty when the person said so.
        public var reasons: [Reason]

        public init(place: Place, others: [Place] = [], reasons: [Reason] = []) {
            self.place = place
            self.others = others
            self.reasons = reasons
        }
    }

    public enum Reason: Hashable, Sendable {
        /// These photos were taken there, at about the same time.
        case photos([EntityID])
        /// An album is called like it.
        case album(EntityID)
        /// The names of the files start like this.
        case names(String)
    }

    /// The groups with the most photos come first.
    public private(set) var groups: [Group] = []
    /// The photos in ``groups`` whose place is nearly certain.
    public private(set) var certain: Set<EntityID> = []
    /// The photos that the person gave a place, in groups with that place as the
    /// suggestion.
    public private(set) var placed: [Group] = []
    /// What the photos in the groups get from others. Those of ``placed`` have
    /// their own place here.
    private var near: [EntityID: Near] = [:]
    /// The photos whose place is from their file.
    private(set) var located = Located([])

    public init() {}

    public var suggested: [Group] { groups.filter { $0.suggestion != nil } }
    public var unknown: [Group] { groups.filter { $0.suggestion == nil } }

    public init(_ photos: [Photo], albums: [Album]) { self.init(photos, albums: albums, towns: PlaceNames.shared.towns(called:)) }

    /// - Parameter towns: finds the towns with some names.
    init(_ photos: [Photo], albums: [Album], towns: (Set<String>) -> [String: [FoundTown]]) {
        located = Located(photos)
        var open: [Shot] = [], undated: [Photo] = [], filled: [Shot] = []
        for photo in photos where photo.trashed == nil {
            if photo.place != nil {
                guard photo.placeOrigin != .file, photo.isBrowsable, let time = photo.clock else { continue }
                filled.append(Shot(photo: photo, time: time, near: photo.place.map { Near(place: $0, photo: photo.id, gap: 0, isCertain: true) }))
                continue
            }
            guard photo.isFromCamera, photo.isBrowsable else { continue }
            guard let time = photo.clock else {
                undated.append(photo)
                continue
            }
            open.append(Shot(photo: photo, time: time, near: photo.placeOrigin == .removed ? nil : located.near(time)))
        }
        for shot in open + filled { near[shot.photo.id] = shot.near }
        // Without a camera, it can be from someone else.
        certain = Set(open.lazy.filter { $0.near?.isCertain == true && $0.photo.camera != nil }.map(\.photo.id))

        let shelf = Shelf(albums)
        placed = Self.outings(filled).map { shots in
            var group = Self.group(shots, shelf)
            group.suggestion = Self.nearby(shots).map { Suggestion(place: $0.place, others: Self.others(shots, than: $0.place), reasons: []) }
            return group
        }
        placed.sort(by: Self.isBefore)

        // Where the person took a place away, nothing is suggested again. These
        // photos are in groups of their own, so that they get no place with others.
        func isRemoved(_ photo: Photo) -> Bool { photo.placeOrigin == .removed }
        let outings = Self.outings(open.filter { !isRemoved($0.photo) }, besides: filled)
        var found = outings.map { Self.group($0, shelf) }
        func groups(_ undated: [Photo]) -> [Group] { shelf.sort(undated).map { Group(days: [Day(photos: $0)], album: shelf.album(of: $0)) } }
        found += groups(undated.filter { !isRemoved($0) })
        let byID = Dictionary((open.map(\.photo) + undated).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hints = found.map { group in (albums: shelf.albums(of: group.photos), names: Self.sharedName(group.photos.compactMap { byID[$0]?.name })) }
        let texts = Set(hints.flatMap { hint in hint.albums.map(\.name) + [hint.names].compactMap(\.self) })
        let named = NameHints(texts, known: Visited(photos.lazy.compactMap(\.place)), towns: towns)
        for index in found.indices {
            var ideas: [(place: Place, reason: Reason)] = []
            if index < outings.count, let near = Self.nearby(outings[index]) { ideas.append((near.place, .photos(near.photos))) }
            if let album = hints[index].albums.first(where: { named[$0.name] != nil }), let town = named[album.name] { ideas.append((town.place, .album(album.id))) }
            if let name = hints[index].names, let town = named[name] { ideas.append((town.place, .names(name))) }
            guard let best = ideas.first else { continue }
            let same = ideas.filter { $0.place.kilometers(to: best.place) < Self.area }
            let others = index < outings.count ? Self.others(outings[index], than: best.place) : []
            found[index].suggestion = Suggestion(place: best.place, others: others, reasons: same.map(\.reason))
        }
        found += Self.outings(open.filter { isRemoved($0.photo) }).map { Self.group($0, shelf) } + groups(undated.filter(isRemoved))
        self.groups = found.sorted(by: Self.isBefore)
    }

    /// What each photo of a group gets when the person confirms its suggestion:
    /// its own place where there's one, and otherwise the group's.
    public func places(of group: Group) -> [EntityID: Place] {
        guard let suggestion = group.suggestion else { return [:] }
        return Dictionary(group.photos.map { ($0, near[$0]?.place ?? suggestion.place) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Times

    /// How far apart two places in one area are at most, in kilometers.
    static let area = 25.0
    static let hour = 3600.0

    struct Near: Hashable, Sendable {
        var place: Place
        /// The photo that was taken there.
        var photo: EntityID
        /// How many seconds are between the two.
        var gap: Double
        var isCertain: Bool
    }

    fileprivate struct Shot {
        var photo: Photo
        var time: Double
        var near: Near?
    }

    /// The photos whose place is from their own file, by time. Others would only
    /// repeat what the app or the person worked out.
    ///
    /// The limits come from 41,000 photos of 188 people with a camera and a phone.
    /// A certain place was right to 25 km for 98 % of them, and a likely one for
    /// 94 %, or for about 85 % on the way from one place to another.
    struct Located: Hashable, Sendable {
        private let known: [LocatedPhoto]

        init(_ photos: [Photo]) {
            known = photos.compactMap { photo in
                guard photo.placeOrigin == .file, let place = photo.place, let time = photo.clock else { return nil }
                return LocatedPhoto(id: photo.id, time: time, place: place)
            }.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
        }

        /// The place in the list of the first from this time on.
        private func first(from time: Double) -> Int {
            var low = 0, high = known.count
            while low < high {
                let middle = (low + high) / 2
                if known[middle].time < time { low = middle + 1 } else { high = middle }
            }
            return low
        }

        func between(_ start: Double, _ end: Double) -> ArraySlice<LocatedPhoto> {
            let from = first(from: start)
            return known[from..<max(from, first(from: end))]
        }

        /// The last before this time and the first after it.
        func around(_ time: Double) -> [LocatedPhoto] {
            let next = first(from: time)
            return [next - 1, next].filter(known.indices.contains).map { known[$0] }
        }

        func near(_ time: Double) -> Near? {
            let low = first(from: time)
            let before = low > 0 ? known[low - 1] : nil, after = low < known.count ? known[low] : nil
            guard let nearest = [before, after].compactMap(\.self).min(by: { abs($0.time - time) < abs($1.time - time) }) else { return nil }
            let gap = abs(nearest.time - time)
            func near(_ isCertain: Bool) -> Near { Near(place: nearest.place, photo: nearest.id, gap: gap, isCertain: isCertain) }
            guard let before, let after else { return gap < hour ? near(true) : gap < 6 * hour ? near(false) : nil }
            let span = after.time - before.time, distance = before.place.kilometers(to: after.place)
            if gap < hour, distance <= area { return near(true) }
            if distance < 5, span < 24 * hour { return near(true) }
            if distance <= area { return gap < 6 * hour || span < 72 * hour ? near(false) : nil }
            // On the way from one place to the other, but much closer to one of them.
            return gap < 6 * hour && span > 9 * gap ? near(false) : nil
        }
    }

    // MARK: Groups

    /// Splits photos where a day passed without one, and between two days in
    /// different areas.
    /// - Parameter others: photos that got a place. Those from the person fill a
    ///   pause, or a group would come apart while they give some days a place.
    private static func outings(_ shots: [Shot], besides others: [Shot] = []) -> [[Shot]] {
        let placed = others.filter { $0.photo.placeOrigin == .person }.map(\.time).sorted()
        var next = 0
        func hasPause(_ start: Double, _ end: Double) -> Bool {
            var last = start
            while next < placed.count, placed[next] < end {
                if placed[next] > last {
                    if placed[next] - last > 24 * hour { return true }
                    last = placed[next]
                }
                next += 1
            }
            return end - last > 24 * hour
        }
        let shots = shots.sorted { ($0.time, $0.photo.id) < ($1.time, $1.photo.id) }
        var days: [[Shot]] = []
        for shot in shots {
            if let last = days.last?.last, last.day == shot.day { days[days.count - 1].append(shot) } else { days.append([shot]) }
        }
        var outings: [[Shot]] = [], area: Place?
        for day in days {
            // It can have a pause of a day only before its first photo.
            let place = nearby(day)?.place
            let isElsewhere = if let area, let place { area.kilometers(to: place) > Self.area } else { false }
            if let last = outings.last?.last, let first = day.first, !hasPause(last.time, first.time), !isElsewhere {
                outings[outings.count - 1] += day
                area = area ?? place
            } else {
                outings.append(day)
                area = place
            }
        }
        return outings
    }

    /// The place that the photos around these agree on most.
    private static func nearby(_ shots: [Shot]) -> (place: Place, photos: [EntityID])? {
        // To about a kilometer, or a large group would compare too many.
        struct Spot: Hashable { var latitude: Int, longitude: Int }
        var spots: [Spot: (place: Place, count: Int, photos: Set<EntityID>)] = [:]
        for near in shots.compactMap(\.near) {
            let spot = Spot(latitude: Int((near.place.latitude * 100).rounded()), longitude: Int((near.place.longitude * 100).rounded()))
            spots[spot, default: (near.place, 0, [])].count += 1
            spots[spot]?.photos.insert(near.photo)
        }
        let all = spots.values.sorted { ($1.count, $0.place.latitude, $0.place.longitude) < ($0.count, $1.place.latitude, $1.place.longitude) }
        var best: (place: Place, votes: Int, photos: Set<EntityID>)?
        for spot in all.prefix(100) {
            let around = all.filter { $0.place.kilometers(to: spot.place) <= area }, votes = around.reduce(0) { $0 + $1.count }
            if votes > best?.votes ?? 0 { best = (spot.place, votes, around.reduce(into: []) { $0.formUnion($1.photos) }) }
        }
        return best.map { ($0.place, $0.photos.sorted()) }
    }

    /// A place for each town where at least a tenth of these photos were, without
    /// the town of another place.
    private static func others(_ shots: [Shot], than place: Place) -> [Place] {
        let names = PlaceNames.shared
        var spots: [Place: Int] = [:], towns: [TownName: (place: Place, count: Int)] = [:]
        for near in shots.compactMap(\.near) { spots[near.place, default: 0] += 1 }
        let sorted = spots.sorted { ($1.value, $0.key.latitude, $0.key.longitude) < ($0.value, $1.key.latitude, $1.key.longitude) }
        for (spot, count) in sorted {
            guard let town = names.town(at: spot) else { continue }
            towns[town, default: (spot, 0)].count += count
        }
        towns[names.town(at: place) ?? TownName(town: "", country: nil, countryCode: "")] = nil
        return towns.values.filter { $0.count * 10 >= shots.count }
            .sorted { ($1.count, $0.place.latitude, $0.place.longitude) < ($0.count, $1.place.latitude, $1.place.longitude) }.map(\.place)
    }

    private static func group(_ shots: [Shot], _ shelf: Shelf) -> Group {
        var days: [Day] = [], last: Int?
        for shot in shots {
            if shot.day != last { days.append(Day(day: PhotoDay(Date(timeIntervalSince1970: shot.time), in: .gmt), photos: [])) }
            days[days.count - 1].photos.append(shot.photo.id)
            last = shot.day
        }
        return Group(days: days, album: shelf.album(of: shots.map(\.photo.id)))
    }

    private static func isBefore(_ a: Group, _ b: Group) -> Bool { (b.count, a.id) < (a.count, b.id) }

    // MARK: Names

    /// The albums by the photos in them.
    private struct Shelf {
        private let albums: [EntityID: Album]
        private var ofPhoto: [EntityID: [EntityID]] = [:]

        init(_ all: [Album]) {
            let real = all.filter { $0.kind == .album }
            albums = Dictionary(real.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for album in real { for photo in album.photos { ofPhoto[photo, default: []].append(album.id) } }
        }

        /// Those with more than half of the photos, the smallest first. It says the
        /// most about them.
        func albums(of photos: [EntityID]) -> [Album] {
            var counts: [EntityID: Int] = [:]
            for photo in photos { for album in ofPhoto[photo] ?? [] { counts[album, default: 0] += 1 } }
            return counts.filter { $0.value * 2 > photos.count }.compactMap { albums[$0.key] }
                .sorted { ($0.photos.count, $0.id) < ($1.photos.count, $1.id) }
        }

        func album(of photos: [EntityID]) -> EntityID? { albums(of: photos).first?.id }

        /// Photos without a date, by their first album. Those without one come together.
        func sort(_ photos: [Photo]) -> [[EntityID]] {
            var sorted: [EntityID: [EntityID]] = [:]
            for photo in photos { sorted[ofPhoto[photo.id]?.min() ?? "", default: []].append(photo.id) }
            return sorted.sorted { $0.key < $1.key }.map(\.value)
        }
    }

    /// What most of the files are called before their number, such as
    /// `Chania` for `Chania 012.jpg`.
    static func sharedName(_ names: [String]) -> String? {
        var counts: [Substring: Int] = [:]
        for name in names {
            var name = name[...]
            if let dot = name.lastIndex(of: "."), dot != name.startIndex { name = name[..<dot] }
            while let last = name.last, !last.isLetter { name.removeLast() }
            if name.count >= 4 { counts[name, default: 0] += 1 }
        }
        guard let most = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), most.value * 5 >= names.count * 3 else { return nil }
        return String(most.key)
    }
}

extension MissingPlaces.Shot {
    /// The day on the camera's clock, counted from 1970.
    fileprivate var day: Int { Int((time / 86_400).rounded(.down)) }
}

extension Photo {
    /// What the camera's clock showed, as if it were in UTC. Two devices agree on
    /// that more often than on the time zone.
    var clock: Double? { taken.map { $0.date.timeIntervalSince1970 + Double($0.offset) } }

    /// Whether it can be from a camera. Screenshots and pictures from the web are nowhere.
    fileprivate var isFromCamera: Bool {
        let name = name.lowercased()
        return ![".png", ".gif", ".webp"].contains(where: name.hasSuffix)
    }
}

extension Place {
    /// The distance on the ground.
    func kilometers(to other: Place) -> Double {
        let radians = Double.pi / 180, a = sin((other.latitude - latitude) * radians / 2), b = sin((other.longitude - longitude) * radians / 2)
        return 12742 * asin(min(1, sqrt(a * a + cos(latitude * radians) * cos(other.latitude * radians) * b * b)))
    }
}
