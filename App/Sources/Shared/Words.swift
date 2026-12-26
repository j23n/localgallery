import Foundation
import GalleryModel
import GalleryPlaces
import SyncKitUI

#if os(iOS)
    import UIKit
#endif

/// Texts that several screens share.
enum Words {
    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count.formatted()) photos" }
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

    /// What the first line of the sync page says, in one line.
    @MainActor static func sync(_ model: SyncModel?) -> String {
        guard let headline = model?.headline else {
            return model?.foundLibrary == true ? "Sync is off" : "Only on this device"
        }
        return headline.kind == .good ? headline.detail ?? headline.title : headline.title
    }

    @MainActor static func symbol(_ model: SyncModel?) -> String {
        if let model, model.badge > 0 { return "exclamationmark.icloud" }
        return switch model?.headline?.kind {
        case nil: "icloud.slash"
        case .good: "checkmark"
        case .busy: "arrow.triangle.2.circlepath"
        case .waits: "exclamationmark.triangle"
        }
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
