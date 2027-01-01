import Foundation
import GalleryModel
import GalleryPlaces

#if os(iOS)
    import UIKit
#endif

/// Texts that several screens share.
enum Words {
    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count.formatted()) photos" }
    static func kind(_ photo: Photo) -> String {
        photo.kind == .video ? "Video" : photo.playsLive ? "Live Photo" : "Photo"
    }
    static func places(_ count: Int) -> String { count == 1 ? "1 place" : "\(count.formatted()) places" }
    static func things(_ count: Int) -> String { count == 1 ? "1 thing to review" : "\(count) things to review" }
    /// At the start of a sentence.
    @MainActor static var thisDevice: String {
        #if os(macOS)
            "This Mac"
        #else
            UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone"
        #endif
    }
    static func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .file)) }

    static func month(_ month: PhotoMonth) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 15)) else {
            return month.id
        }
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = .gmt
        return date.formatted(style)
    }

    /// Such as "August to December 2026" or "1999 to 2026", for months that start with the newest.
    static func months(_ months: [PhotoMonth]) -> String {
        guard let new = months.first, let old = months.last else { return "" }
        guard new.id != old.id else { return month(new) }
        // With the months, it wouldn't fit next to an iPhone's buttons.
        guard old.year == new.year else { return "\(old.year) to \(new.year)" }
        return "\(month(old).replacing(" \(old.year)", with: "")) to \(month(new))"
    }

    /// Such as "Oct".
    static func shortMonth(_ day: PhotoDay) -> String { format(day, .dateTime.month(.abbreviated)) }

    /// Such as "October 11".
    static func dayAndMonth(_ day: PhotoDay) -> String { format(day, .dateTime.month(.wide).day()) }

    /// Such as "2026", "October 2026" or "Oct 9 – 12, 2026".
    static func dates(_ dates: PhotoDates) -> String {
        if let year = dates.wholeYear { return String(year) }
        if let month = dates.wholeMonth { return format(month, .dateTime.month(.wide).year()) }
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
        guard dates.first != dates.last else { return format(dates.first, day) }
        var style = Date.IntervalFormatStyle.interval.day().month(.abbreviated).year()
        style.timeZone = .gmt
        return (dates.first.noon(in: .gmt)..<dates.last.noon(in: .gmt)).formatted(style)
    }

    private static func format(_ day: PhotoDay, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = .gmt
        return day.noon(in: .gmt).formatted(style)
    }

    /// The date and time on the clock where the photo was taken.
    static func taken(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .long, time: .shortened)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    /// Such as "Sunday, October 11, 2026", where the photo was taken.
    static func weekday(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .complete, time: .omitted)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    /// The time on the clock where the photo was taken.
    static func time(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    /// The time on a camera's clock, which is in seconds as in `LocatedPhoto`.
    static func clock(_ time: Double) -> String {
        self.time(CaptureDate(date: Date(timeIntervalSince1970: time), offset: 0))
    }

    /// Such as "9:10 – 11:05 AM" on a camera's clock.
    static func clock(_ start: Double, to end: Double) -> String {
        guard end - start >= 60 else { return clock(start) }
        var style = Date.IntervalFormatStyle.interval.hour().minute()
        style.timeZone = .gmt
        return (Date(timeIntervalSince1970: start)..<Date(timeIntervalSince1970: end)).formatted(style)
    }

    /// Such as "9 AM" on a camera's clock, or "Oct 11" at midnight.
    static func hour(_ time: Double) -> String {
        let isMidnight = time.truncatingRemainder(dividingBy: 86_400) == 0
        var style = isMidnight ? Date.FormatStyle.dateTime.month(.abbreviated).day() : .dateTime.hour()
        style.timeZone = .gmt
        return Date(timeIntervalSince1970: time).formatted(style)
    }

    /// Such as "8 min" or "1 hr, 5 min".
    static func span(_ seconds: Double) -> String {
        Duration.seconds(max(60, (seconds / 60).rounded(.up) * 60)).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }

    static func day(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    static func when(_ date: Date) -> String {
        isRecent(date)
            ? date.formatted(.dateTime.weekday(.wide).hour().minute())
            : date.formatted(.dateTime.month().day().year().hour().minute())
    }

    static func author(_ author: Author) -> String { "\(author.device), \(when(author.date))" }

    /// Without the time once it's some days ago, for a narrow column.
    static func shortAuthor(_ author: Author) -> String {
        isRecent(author.date)
            ? self.author(author) : "\(author.device), \(author.date.formatted(.dateTime.month().day().year()))"
    }

    private static func isRecent(_ date: Date) -> Bool { Date.now.timeIntervalSince(date) < 6 * 86_400 }

    /// The nearest town, or the coordinates where there's none.
    static func place(_ place: Place) -> String { PlaceNames.shared.name(of: place) ?? coordinates(place) }

    /// Such as "Around Grainau, Germany", for a place that's only roughly known.
    static func around(_ place: Place) -> String {
        let name = self.place(place)
        return name.hasPrefix("Near ") ? name : "Around \(name)"
    }

    /// Such as "Grainau and Garmisch-Partenkirchen" when photos were in two towns.
    static func around(_ suggestion: MissingPlaces.Suggestion) -> String {
        guard let second = suggestion.others.first else { return around(suggestion.place) }
        let more = suggestion.others.count - 1
        let first = town(suggestion.place)
        return more == 0 ? "\(first) and \(town(second))" : "\(first), \(town(second)) and \(more) more"
    }

    /// Such as "Grainau", without its country.
    static func town(_ place: Place) -> String { PlaceNames.shared.town(at: place)?.town ?? coordinates(place) }

    static func coordinates(_ place: Place) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4))
        return "\(place.latitude.formatted(style)), \(place.longitude.formatted(style))"
    }

    /// Such as "Nature › Lake".
    static func tag(_ tag: String) -> String { tag.replacing("/", with: " › ") }

    /// Such as "4032 × 3024, 4.2 MB".
    static func size(_ photo: Photo) -> String {
        let pixels = photo.width > 0 ? "\(photo.width) × \(photo.height)" : nil
        return [pixels, bytes(photo.originalBytes)].compactMap(\.self).joined(separator: ", ")
    }

    /// Such as "Crop, light, color".
    static func steps(_ edit: PhotoEdit) -> String {
        guard let steps = edit.steps else { return "Finished picture" }
        let names = steps.names.map { name in
            switch name {
            case .angle: "rotation"
            case .crop: "crop"
            case .light: "light"
            case .color: "color"
            case .mono: "black and white"
            }
        }
        return names.isEmpty ? "No changes" : capitalized(names.joined(separator: ", "))
    }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func symbol(_ kind: Device.Kind) -> String {
        switch kind {
        case .mac: "laptopcomputer"
        case .phone: "iphone"
        case .pad: "ipad"
        }
    }
}
