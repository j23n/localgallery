import Foundation
import GalleryModel
import GalleryPlaces

/// All memories in a library, and which of them each day shows.
///
/// They depend only on the library and the day. So nothing about them is
/// stored but which ones are hidden, and every device shows the same.
public struct Memories: Sendable {
    /// Trips, busy days and albums, newest first, without the hidden ones.
    public let all: [Memory]
    /// What the person hid, newest first.
    public let hidden: [Memory]
    private let shots: [Int: [Shot]]
    private let hiddenIDs: Set<String>

    /// How many a day shows.
    public static let perDay = 10
    /// It takes a while until something is a memory.
    private static let age = 14
    private static let fewestOnThisDay = 3

    public init(_ state: LibraryState) { self.init(state, names: PlaceNames.shared.town) }

    init(_ state: LibraryState, names: @escaping (Place) -> TownName?) {
        let shots = Shot.all(in: state)
        let found = Finder(shots, albums: state.albums, names: names).memories()
        let byDay = Dictionary(grouping: shots, by: \.day.dayOfYear)
        let ids = state.hiddenMemories
        func isHidden(_ memory: Memory) -> Bool { ids.contains(memory.id) || ids.contains(where: memory.isHidden) }
        let days = byDay.compactMap { ids.contains(Self.id(onDay: $0.key)) ? Self.onThisDay($0.key, $0.value, today: nil) : nil }

        self.shots = byDay
        hiddenIDs = ids
        all = found.filter { !isHidden($0) }
        hidden = (found.filter(isHidden) + days).sorted { ($0.end.date, $0.id) > ($1.end.date, $1.id) }
    }

    /// The memories to show on a day, the most fitting first.
    public func on(_ date: Date, timeZone: TimeZone = .current) -> [Memory] {
        let today = Day(date, offset: timeZone.secondsFromGMT(for: date))
        let old = all.filter { today.number - Day($0.end).number >= Self.age }
        // A draw in which some have better chances. Each has its own number,
        // so a new photo in one doesn't move the others.
        let drawn = old.map { memory in (memory, -log(Self.chance(of: memory.id, on: today)) / Self.weight(of: memory, on: today)) }
            .sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0)
        return Array((onThisDay(today).map { [$0] } ?? []) + drawn.prefix(Self.perDay)).prefix(Self.perDay).map { $0 }
    }

    /// The IDs to take out of `LibraryState.hiddenMemories` to show a memory again.
    public func idsHiding(_ memory: Memory) -> [String] { hiddenIDs.filter(memory.isHidden).sorted() }

    // MARK: The day's draw

    private static func weight(of memory: Memory, on today: Day) -> Double {
        var weight =
            switch memory.kind {
            case .trip: 3.0
            case .album: 1.5
            case .busyDays, .onThisDay: 1.0
            }
        weight *= 1 + Double(memory.photos.count) / Double(Memory.limit)
        // Around the days of the year when it happened.
        if today.number - Day(memory.end).number > 300, Day(memory.start).distanceInYear(to: today) <= 3 { weight *= 8 }
        return weight
    }

    /// A number above 0 and at most 1 that looks random, but is the same on every device.
    private static func chance(of id: String, on day: Day) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(id) \(day)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        // Without this, days in a row would get numbers close to each other.
        hash = (hash ^ hash >> 30) &* 0xbf58_476d_1ce4_e5b9
        hash = (hash ^ hash >> 27) &* 0x94d0_49bb_1331_11eb
        hash ^= hash >> 31
        return Double(hash >> 11 + 1) / Double(1 << 53)
    }

    // MARK: On this day

    private static func id(onDay day: Int) -> String {
        func pad(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return "on/\(pad(day / 100))-\(pad(day % 100))"
    }

    private func onThisDay(_ today: Day) -> Memory? {
        let day = today.dayOfYear
        guard !hiddenIDs.contains(Self.id(onDay: day)) else { return nil }
        var found = shots[day] ?? []
        // Without a February 29, its photos come a day earlier.
        if day == 228, Day(number: today.number + 1).dayOfYear != 229 { found += shots[229] ?? [] }
        return Self.onThisDay(day, found.filter { $0.day.year < today.year }.sorted { $0.date.date < $1.date.date }, today: today)
    }

    /// - Parameter today: nil for the list of hidden memories.
    private static func onThisDay(_ day: Int, _ shots: [Shot], today: Day?) -> Memory? {
        let moments = Shot.moments(shots), years = Set(moments.map(\.day.year))
        guard let first = moments.first, moments.count >= (today == nil ? 1 : fewestOnThisDay) else { return nil }
        let title: String
        if let today, years.count == 1 {
            let ago = today.year - first.day.year
            title = ago == 1 ? "One year ago today" : "\(ago) years ago today"
        } else if today != nil {
            title = "On this day"
        } else {
            title = "Every " + first.day.text(.dateTime.month(.wide).day())
        }
        return Memory(id: id(onDay: day), kind: .onThisDay, title: title, shots: moments)
    }
}

/// What finding memories needs of a photo.
struct Shot: Sendable {
    var id: EntityID
    /// Its place in ``all(in:)``. To compare these is much faster than the IDs.
    var number = 0
    var date: CaptureDate
    var day: Day
    var place: Place?
    /// How likely it's a good one, as far as anyone can tell without looking at it.
    var quality: Int

    /// The photos with a date that a grid shows, oldest first. Photos of
    /// someone hidden stay out of memories.
    static func all(in state: LibraryState) -> [Shot] {
        let hidden = Set(state.people.filter(\.isHidden).map(\.id))
        // The library has the newest first, so they are nearly sorted.
        var shots = state.photos.reversed().compactMap { photo -> Shot? in
            guard photo.isBrowsable, let taken = photo.taken, !photo.people.contains(where: hidden.contains) else { return nil }
            var quality = 0
            if photo.isFavorite { quality += 4 }
            if !photo.people.isEmpty { quality += 1 }
            if !photo.caption.isEmpty { quality += 1 }
            if photo.shownEdit != nil { quality += 1 }
            if photo.kind == .video { quality -= 3 }
            return Shot(id: photo.id, date: taken, day: Day(taken), place: photo.place, quality: quality)
        }
        func isBefore(_ a: Shot, _ b: Shot) -> Bool { a.date.date == b.date.date ? a.id < b.id : a.date.date < b.date.date }
        let isSorted = zip(shots, shots.dropFirst()).allSatisfy { !isBefore($1, $0) }
        if !isSorted { shots.sort(by: isBefore) }
        for index in shots.indices { shots[index].number = index }
        return shots
    }

    /// The best of the photos taken within a minute of each other.
    static func moments(_ shots: [Shot]) -> [Shot] {
        var result: [Shot] = [], start = Date.distantPast
        for shot in shots {
            if let last = result.last, shot.date.date.timeIntervalSince(start) < 60 {
                if shot.quality > last.quality { result[result.count - 1] = shot }
            } else {
                result.append(shot)
                start = shot.date.date
            }
        }
        return result
    }
}

extension Memory {
    /// - Parameter shots: at least one, oldest first.
    init(id: String, kind: Kind, title: String, cover: EntityID? = nil, shots: [Shot]) {
        let chosen = Self.choose(shots)
        self.id = id
        self.kind = kind
        self.title = title
        photos = chosen.map(\.id)
        // The first third says more of a trip than the way there.
        let third = chosen.count / 3
        let best = chosen.indices.max { a, b in
            (chosen[a].quality, -abs(a - third), -a) < (chosen[b].quality, -abs(b - third), -b)
        }
        self.cover = cover.flatMap { cover in chosen.contains { $0.id == cover } ? cover : nil } ?? best.map { chosen[$0].id } ?? ""
        start = shots.first?.date ?? CaptureDate(date: .distantPast, offset: 0)
        end = shots.last?.date ?? start
    }

    /// The best photo of each of up to ``limit`` parts of the same size.
    static func choose(_ shots: [Shot]) -> [Shot] {
        guard shots.count > limit else { return shots }
        return (0..<limit).compactMap { part in
            shots[(part * shots.count / limit)..<((part + 1) * shots.count / limit)].max { a, b in a.quality < b.quality }
        }
    }
}
