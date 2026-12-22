import Foundation
import GalleryModel

/// Texts that several screens share.
enum Words {
    static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count.formatted()) photos" }
    static func things(_ count: Int) -> String { count == 1 ? "1 thing to review" : "\(count) things to review" }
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

    /// The date and time on the clock where the photo was taken.
    static func taken(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .long, time: .shortened)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    static func day(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }

    static func when(_ date: Date) -> String {
        Date.now.timeIntervalSince(date) < 6 * 86_400
            ? date.formatted(.dateTime.weekday(.wide).hour().minute())
            : date.formatted(.dateTime.month().day().year().hour().minute())
    }

    static func author(_ author: Author) -> String { "\(author.device), \(when(author.date))" }

    static func place(_ place: Place) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4))
        return "\(place.latitude.formatted(style)), \(place.longitude.formatted(style))"
    }

    /// Such as "Crop, light and color".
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
        return names.isEmpty ? "No changes" : capitalized(names.formatted(.list(type: .and)))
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
