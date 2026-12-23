import Foundation
import GalleryModel

/// Photos that belong together, with a title.
public struct Memory: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        /// This day in earlier years.
        case onThisDay
        case trip
        /// A day or a few in a row with many more photos than usual, at home.
        case busyDays
        case album
    }

    /// The same on every device: `on/12-23`, `days/2026-10-09` with its first
    /// day, or `album/` with the album's ID.
    public let id: String
    public var kind: Kind
    public var title: String
    public var cover: EntityID
    /// The best ones, at most ``limit``, oldest first.
    public var photos: [EntityID]
    /// When the first and the last of its photos were taken.
    public var start: CaptureDate
    public var end: CaptureDate

    public static let limit = 60

    /// For under the title, such as `Oct 9 – 12, 2026`, or `2019 – 2024` for
    /// this day in several years.
    public var dates: String {
        let first = Day(start), last = Day(end)
        if kind == .onThisDay, first.year != last.year { return "\(first.year) – \(last.year)" }
        var day = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        day.timeZone = .gmt
        guard first != last else { return first.date.formatted(day) }
        var range = Date.IntervalFormatStyle.interval.day().month(.abbreviated).year()
        range.timeZone = .gmt
        return (first.date..<last.date).formatted(range)
    }

    /// Whether someone who hid a memory with this ID meant this one. A trip
    /// stays hidden when an earlier photo of it is added, which changes its ID.
    func isHidden(by other: String) -> Bool {
        if other == id { return true }
        guard kind == .trip || kind == .busyDays, let day = Self.day(in: other) else { return false }
        return (Day(start)...Day(end)).contains(day)
    }

    static func id(from day: Day) -> String { "days/\(day)" }

    private static func day(in id: String) -> Day? {
        guard id.hasPrefix("days/") else { return nil }
        let parts = id.dropFirst(5).split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? Day(year: parts[0], month: parts[1], day: parts[2]) : nil
    }
}

/// A day on the calendar where a photo was taken. It's a number, because a
/// large library has tens of thousands of them to compare.
struct Day: Hashable, Comparable, CustomStringConvertible {
    /// Days since January 1, 1970.
    let number: Int

    init(number: Int) { self.number = number }

    init(_ date: Date, offset: Int) {
        number = Int(((date.timeIntervalSince1970 + Double(offset)) / 86400).rounded(.down))
    }

    init(_ taken: CaptureDate) { self.init(taken.date, offset: taken.offset) }

    /// Years that begin in March have the leap day at their end, and every 400
    /// years are alike.
    init(year: Int, month: Int, day: Int) {
        let year = month <= 2 ? year - 1 : year
        let era = (year >= 0 ? year : year - 399) / 400, yearOfEra = year - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        number = era * 146097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719468
    }

    private var parts: (year: Int, month: Int, day: Int) {
        let shifted = number + 719468, era = (shifted >= 0 ? shifted : shifted - 146096) / 146097
        let dayOfEra = shifted - era * 146097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * shiftedMonth + 2) / 5 + 1)
    }

    var year: Int { parts.year }
    var month: Int { parts.month }

    /// The month and the day in one number, such as 1223.
    var dayOfYear: Int {
        let parts = parts
        return parts.month * 100 + parts.day
    }

    /// Monday is 0.
    var weekday: Int { ((number + 3) % 7 + 7) % 7 }

    /// Its noon in UTC, to write it with `Date.FormatStyle`.
    var date: Date { Date(timeIntervalSince1970: Double(number) * 86400 + 43200) }

    func text(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = .gmt
        return date.formatted(style)
    }

    /// How many days it is from the same day in another year, at most half a year.
    func distanceInYear(to other: Day) -> Int {
        let days = abs(number - Day(year: year, month: other.month, day: other.dayOfYear % 100).number)
        return min(days, 365 - min(days, 365))
    }

    static func < (a: Day, b: Day) -> Bool { a.number < b.number }

    /// Such as `2026-10-09`.
    var description: String {
        func pad(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let parts = parts
        return "\(parts.year)-\(pad(parts.month))-\(pad(parts.day))"
    }
}
