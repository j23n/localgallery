import Foundation

/// What a search looks for. A photo has to fit all of it.
public struct PhotoSearch: Hashable, Sendable {
    /// Words from the name, caption, tags, people or place.
    public var text: String
    /// Everyone who is on the photo, in the order they were chosen.
    public var people: [EntityID]
    /// A photo fits a tag with the tags below it, too.
    public var tags: [String]
    public var dates: PhotoDates?

    public init(text: String = "", people: [EntityID] = [], tags: [String] = [], dates: PhotoDates? = nil) {
        self.text = text
        self.people = people
        self.tags = tags
        self.dates = dates
    }

    /// Whether there's more than text.
    public var hasFilters: Bool { !people.isEmpty || !tags.isEmpty || dates != nil }

    /// Whether it looks for nothing, and so would find every photo.
    public var isEmpty: Bool { !hasFilters && text.allSatisfy(\.isWhitespace) }

    /// The photos that fit, in the same order.
    public func found(
        in photos: [Photo], people names: [EntityID: String], placeName: (Place) -> String? = { _ in nil }
    ) -> [Photo] {
        let seconds = dates?.seconds
        return photos.filter { photo in
            // The cheap ones first.
            people.allSatisfy(photo.people.contains)
                && tags.allSatisfy(photo.hasTag)
                && (seconds?.contains(photo.localSeconds) ?? true)
                && photo.matches(text, people: names, placeName: placeName)
        }
    }

    /// Adds the person, or takes them off again.
    public mutating func toggle(person: EntityID) { people.toggle(person) }
    public mutating func toggle(tag: String) { tags.toggle(tag) }
}

extension Array where Element: Equatable {
    fileprivate mutating func toggle(_ element: Element) {
        if contains(element) { removeAll { $0 == element } } else { append(element) }
    }
}

/// A day in the calendar, wherever the photo was taken.
public struct PhotoDay: Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day that a clock in this time zone shows.
    public init(_ date: Date, in zone: TimeZone = .current) {
        let parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: date)
        self.init(parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }

    /// Its noon, which has the same date in every calendar of that time zone.
    public func noon(in zone: TimeZone = .current) -> Date {
        Self.calendar(zone).date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    /// Its start on a clock that shows UTC, in seconds since 1970.
    fileprivate var start: Double { noon(in: .gmt).timeIntervalSince1970 - 43_200 }

    public static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

/// From one day to another, with both of them.
public struct PhotoDates: Hashable, Sendable {
    public private(set) var first: PhotoDay
    public private(set) var last: PhotoDay

    /// In either order.
    public init(_ a: PhotoDay, _ b: PhotoDay) {
        first = min(a, b)
        last = max(a, b)
    }

    public static func year(_ year: Int) -> PhotoDates { PhotoDates(PhotoDay(year, 1, 1), PhotoDay(year, 12, 31)) }

    public static func month(_ year: Int, _ month: Int) -> PhotoDates {
        let next = month == 12 ? PhotoDay(year + 1, 1, 1) : PhotoDay(year, month + 1, 1)
        return PhotoDates(PhotoDay(year, month, 1), PhotoDay(next.noon(in: .gmt).addingTimeInterval(-86_400), in: .gmt))
    }

    /// The last days up to today, with today.
    public static func last(days: Int, today: PhotoDay) -> PhotoDates {
        let first = today.noon(in: .gmt).addingTimeInterval(-86_400 * Double(max(1, days) - 1))
        return PhotoDates(PhotoDay(first, in: .gmt), today)
    }

    /// The year, when it's exactly one.
    public var wholeYear: Int? { self == .year(first.year) ? first.year : nil }

    /// The first day of the month, when it's exactly one.
    public var wholeMonth: PhotoDay? { self == .month(first.year, first.month) ? first : nil }

    /// What `Photo.localSeconds` can be on these days.
    fileprivate var seconds: Range<Double> { first.start..<(last.start + 86_400) }
}

extension Photo {
    /// The time on the clock where it was taken, as seconds since 1970 in UTC.
    /// Without a date, it counts from when it was added, as in the months of the grid.
    fileprivate var localSeconds: Double {
        let offset = taken?.offset ?? TimeZone.current.secondsFromGMT(for: added)
        return sortDate.timeIntervalSince1970 + Double(offset)
    }
}

/// How many photos have a tag or one below it.
public struct TagCount: Identifiable, Hashable, Sendable {
    public var tag: String
    public var photos: Int

    public var id: String { tag }

    public init(tag: String, photos: Int) {
        self.tag = tag
        self.photos = photos
    }

    /// Whether it's the tag that a typed text means: one of its words starts with it.
    public func fits(_ text: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
        let typed = text.split { $0 == "/" || $0.isWhitespace }
        let words = tag.split { $0 == "/" || $0.isWhitespace }
        return typed.allSatisfy { part in words.contains { $0.range(of: part, options: options) != nil } }
    }
}

/// What can narrow a search down further: who and what is on the photos it found.
public struct SearchChoices: Hashable, Sendable {
    /// How many of the photos each person is on.
    public private(set) var people: [EntityID: Int] = [:]
    /// By name, so that a tag comes right before those below it.
    public private(set) var tags: [TagCount] = []

    public init() {}

    public init(_ photos: [Photo]) {
        // Each tag with those above it, as numbers. A library has few different
        // tags on many photos.
        var numbers: [String: Int] = [:], paths: [[Int]] = []
        func number(_ tag: String) -> Int {
            if let known = numbers[tag] { return known }
            let above = tag.lastIndex(of: "/").map { paths[number(String(tag[..<$0]))] } ?? []
            numbers[tag] = paths.count
            paths.append([paths.count] + above)
            return paths.count - 1
        }
        var counts: [Int] = [], last: [Int] = []
        for (index, photo) in photos.enumerated() {
            for (place, person) in photo.people.enumerated() where !photo.people[..<place].contains(person) { people[person, default: 0] += 1 }
            for tag in photo.tags where !tag.isEmpty {
                let path = paths[number(tag)]
                if counts.count < paths.count {
                    counts += Array(repeating: 0, count: paths.count - counts.count)
                    last += Array(repeating: -1, count: paths.count - last.count)
                }
                // Once for the photo, even when it has two tags below the same one.
                for number in path where last[number] != index {
                    counts[number] += 1
                    last[number] = index
                }
            }
        }
        tags = numbers.filter { !$0.key.isEmpty && counts[$0.value] > 0 }.map { TagCount(tag: $0.key, photos: counts[$0.value]) }.sorted {
            $0.tag.split(separator: "/").lexicographicallyPrecedes($1.tag.split(separator: "/")) {
                let order = $0.localizedStandardCompare($1)
                return order == .orderedSame ? $0 < $1 : order == .orderedAscending
            }
        }
    }

    /// The same beside something else.
    init(of photos: [Photo]) async { self.init(photos) }

    /// The tags in the most photos, without one that says no more than the one below it.
    public func mainTags(_ count: Int) -> [TagCount] {
        let same = Set(tags.compactMap { below in
            below.tag.lastIndex(of: "/").map { TagCount(tag: String(below.tag[..<$0]), photos: below.photos) }
        })
        return Array(
            tags.filter { !same.contains($0) }.sorted { ($1.photos, $0.tag) < ($0.photos, $1.tag) }.prefix(count))
    }
}

extension Array where Element == PhotoMonth {
    /// The years and months with photos that a typed text may mean, newest
    /// first: `2026`, `october` or `oct 2026`.
    public func dates(matching text: String, locale: Locale = .current) -> [PhotoDates] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        let years = words.filter { $0.count == 4 }.compactMap { Int($0) }
        let names = words.filter { Int($0) == nil }
        // Something else is in the text when there's another word.
        guard years.count <= 1, names.count <= 1, years.count + names.count == words.count else { return [] }
        let shown = filter { !$0.photos.isEmpty && (years.isEmpty || years[0] == $0.year) }
        guard let name = names.first else { return shown.isEmpty ? [] : [.year(years[0])] }
        guard name.count >= 3 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
        let months = Set(calendar.standaloneMonthSymbols.indices.filter {
            calendar.standaloneMonthSymbols[$0].range(of: name, options: options, locale: locale) != nil
        }.map { $0 + 1 })
        return shown.filter { months.contains($0.month) }.map { .month($0.year, $0.month) }
    }
}
