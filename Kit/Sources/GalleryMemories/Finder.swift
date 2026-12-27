import Foundation
import GalleryModel
import GalleryPlaces

/// Finds trips, busy days and albums that make a memory.
struct Finder {
    /// All of them, each at its number.
    private let shots: [Shot]
    private let albums: [Album]
    private let names: (Place) -> TownName?
    private let home: Home
    /// A small library has memories with fewer photos.
    private let fewest: Int

    init(_ shots: [Shot], albums: [Album], names: @escaping (Place) -> TownName?) {
        self.shots = shots
        self.albums = albums
        self.names = names
        home = Home(shots)
        fewest = min(12, max(4, shots.count / 40))
    }

    /// Newest first.
    func memories() -> [Memory] {
        var events = trips()
        var isAway = [Bool](repeating: false, count: shots.count)
        for event in events { for shot in event.shots { isAway[shot.number] = true } }
        events += busyDays(shots.filter { !isAway[$0.number] })

        var result: [Memory] = [], taken: Set<EntityID> = []
        let shotsOfAlbums = shotsOfAlbums(), named = albums(matching: events, shotsOfAlbums)
        for (index, event) in events.enumerated() {
            let album = named[index], days = event.shots[0].day...event.shots[event.shots.count - 1].day
            if let album { taken.insert(album.id) }
            result.append(
                Memory(
                    id: Memory.id(from: days.lowerBound), kind: event.isTrip ? .trip : .busyDays,
                    title: album?.name ?? title(of: event, days), cover: album?.cover, shots: Shot.moments(event.shots)))
        }
        for (album, found) in zip(albums, shotsOfAlbums) where !found.isEmpty && !taken.contains(album.id) {
            // One with most of the library in it says nothing.
            guard album.photos.count >= fewest, album.photos.count * 2 < shots.count else { continue }
            let moments = Shot.moments(found.sorted().map { shots[$0] })
            guard moments.count >= fewest else { continue }
            result.append(Memory(id: "album/" + album.id, kind: .album, title: album.name, cover: album.cover, shots: moments))
        }
        return result.sorted { ($0.end.date, $0.id) > ($1.end.date, $1.id) }
    }

    private struct Event {
        var isTrip: Bool
        /// Oldest first, never empty.
        var shots: [Shot]
    }

    private func isEnough(_ shots: [Shot], _ count: Int) -> Bool { shots.count >= count && Shot.moments(shots).count >= count }

    // MARK: Trips

    /// The times away from home. Two days without a photo end one.
    private func trips() -> [Event] {
        var runs: [ClosedRange<Day>] = [], start: Shot?, last: Shot?
        func finish() {
            if let first = start, let last { runs.append(first.day...max(first.day, last.day)) }
            start = nil
        }
        for shot in shots {
            guard let place = shot.place else { continue }
            guard !home.contains(place) else {
                finish()
                continue
            }
            if start != nil, let last, shot.date.date.timeIntervalSince(last.date.date) > 48 * 3600 { finish() }
            if start == nil { start = shot }
            last = shot
        }
        finish()

        // With the photos of those days that don't know their place, such as
        // those of a camera.
        var result: [Event] = [], next = 0
        for days in runs {
            while next < shots.count, shots[next].day < days.lowerBound { next += 1 }
            var found: [Shot] = []
            while next < shots.count, shots[next].day <= days.upperBound {
                if shots[next].place.map({ !home.contains($0) }) ?? true { found.append(shots[next]) }
                next += 1
            }
            if isEnough(found, fewest) { result.append(Event(isTrip: true, shots: found)) }
        }
        return result
    }

    // MARK: Busy days

    /// Days with many more photos than usual. Those in a row belong together.
    private func busyDays(_ shots: [Shot]) -> [Event] {
        var days: [[Shot]] = []
        for shot in shots {
            if days.last?.last?.day == shot.day { days[days.count - 1].append(shot) } else { days.append([shot]) }
        }
        guard !days.isEmpty else { return [] }
        let many = max(fewest, shots.count * 3 / days.count)
        var result: [Event] = []
        for day in days where isEnough(day, many) {
            if let last = result.last?.shots.last, last.day.number + 1 == day[0].day.number {
                result[result.count - 1].shots += day
            } else {
                result.append(Event(isTrip: false, shots: day))
            }
        }
        return result
    }

    // MARK: Names

    /// The numbers of the shots in each album. Nothing for folders and albums
    /// without a name.
    private func shotsOfAlbums() -> [[Int]] {
        let hasAlbums = albums.contains { !$0.photos.isEmpty }
        var numbers = Dictionary<EntityID, Int>(minimumCapacity: hasAlbums ? shots.count : 0)
        if hasAlbums { for shot in shots { numbers[shot.id] = shot.number } }
        return albums.map { $0.kind == .album && !$0.name.isEmpty ? $0.photos.compactMap { numbers[$0] } : [] }
    }

    /// The album with mostly the same photos, for each event that has one.
    private func albums(matching events: [Event], _ shotsOfAlbums: [[Int]]) -> [Int: Album] {
        var eventOf = [Int?](repeating: nil, count: shots.count)
        for (index, event) in events.enumerated() { for shot in event.shots { eventOf[shot.number] = index } }
        var result: [Int: (album: Album, shared: Int)] = [:]
        for (album, found) in zip(albums, shotsOfAlbums) where !found.isEmpty {
            var shared: [Int: Int] = [:]
            for number in found { if let event = eventOf[number] { shared[event, default: 0] += 1 } }
            for (event, count) in shared
            where count * 10 >= album.photos.count * 6 && count * 10 >= events[event].shots.count * 6 && count > result[event]?.shared ?? 0 {
                result[event] = (album, count)
            }
        }
        return result.mapValues(\.album)
    }

    private func title(of event: Event, _ days: ClosedRange<Day>) -> String {
        // Enough of them to know where it was.
        let towns = Memory.choose(event.shots.filter { $0.place != nil }).compactMap { $0.place.flatMap(names) }
        if event.isTrip {
            let middle = Day(number: (days.lowerBound.number + days.upperBound.number) / 2)
            let isLong = days.upperBound.number - days.lowerBound.number > 62
            let time = isLong ? String(middle.year) : middle.text(.dateTime.month(.wide))
            return "\(whereabouts(towns) ?? "Away") in \(time)"
        }
        let time =
            switch days.upperBound.number - days.lowerBound.number {
            case 0: "A " + days.lowerBound.text(.dateTime.weekday(.wide))
            case 1 where days.lowerBound.weekday == 5: "A weekend"
            case let more: "\(more + 1) days"
            }
        // At home only some of the photos may know their place.
        let place = towns.count * 3 >= min(event.shots.count, Memory.limit) ? Self.most(towns.map(\.town)).first?.name : nil
        return "\(time) in \(place ?? days.lowerBound.text(.dateTime.month(.wide)))"
    }

    /// The town, when most photos are from there; otherwise the countries, or
    /// two towns in the country that someone lives in.
    private func whereabouts(_ places: [TownName]) -> String? {
        let towns = Self.most(places.map(\.town)), countries = Self.most(places.map { $0.country ?? $0.countryCode })
        guard let town = towns.first, let country = countries.first else { return nil }
        if town.count * 2 > places.count { return town.name }
        if country.count * 10 >= places.count * 8 {
            let isHome = home.middle.flatMap(names).map { $0.countryCode == places.first { ($0.country ?? $0.countryCode) == country.name }?.countryCode }
            return isHome == true ? "\(town.name) and \(towns[1].name)" : country.name
        }
        switch countries.count {
        case 2: return "\(countries[0].name) and \(countries[1].name)"
        case 3: return "\(countries[0].name), \(countries[1].name) and \(countries[2].name)"
        default: return "\(countries.count) countries"
        }
    }

    /// The names with how often they occur, the most frequent first.
    private static func most(_ names: [String]) -> [(name: String, count: Int)] {
        Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +).map { (name: $0.key, count: $0.value) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }
}

/// Where someone lives or has lived: parts of the world with photos from many
/// days, over a long time.
struct Home {
    /// About 11 km high, and as wide at the equator.
    private struct Cell: Hashable {
        var row: Int
        var column: Int

        init(row: Int, column: Int) {
            self.row = row
            self.column = column
        }

        init(_ place: Place) {
            row = Int((place.latitude * 10).rounded(.down))
            column = Int((place.longitude * 10).rounded(.down))
        }
    }

    private var cells: Set<Cell> = []
    /// Where most of the photos at home are from.
    private(set) var middle: Place?

    init(_ shots: [Shot]) {
        var days: [Cell: (days: Set<Day>, place: Place)] = [:], all: Set<Day> = []
        for shot in shots {
            guard let place = shot.place else { continue }
            all.insert(shot.day)
            days[Cell(place), default: ([], place)].days.insert(shot.day)
        }
        guard let first = all.min(), let last = all.max() else { return }
        // Less in a library that hasn't been there for a year yet.
        let long = min(180, max(30, (last.number - first.number) / 2)), many = min(30, max(10, all.count / 4))
        let homes = days.filter { _, cell in
            guard cell.days.count >= many, let first = cell.days.min(), let last = cell.days.max() else { return false }
            return last.number - first.number >= long
        }
        // With the cells around them, or a home at the edge of one would be cut in two.
        for cell in homes.keys {
            for row in -1...1 { for column in -1...1 { cells.insert(Cell(row: cell.row + row, column: cell.column + column)) } }
        }
        middle = homes.max { a, b in (a.value.days.count, a.key.row, a.key.column) < (b.value.days.count, b.key.row, b.key.column) }?.value.place
    }

    func contains(_ place: Place) -> Bool { cells.contains(Cell(place)) }
}
