import Foundation
import GalleryModel

/// A memory that a widget can show, with one photo for all of it.
public struct WidgetMemory: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// Such as `Oct 9 – 12, 2026`.
    public var dates: String
    public var photo: WidgetPhoto

    public init(id: String, title: String, dates: String, photo: WidgetPhoto) {
        self.id = id
        self.title = title
        self.dates = dates
        self.photo = photo
    }

    /// How many a widget shows on one day, and for how many hours each.
    public static let perDay = 4
    static let hours = 24 / perDay

    /// Such as `2026-12-23`.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }
}

extension WidgetPlan {
    /// A memory to copy for the widgets.
    public struct Memory: Hashable, Sendable {
        public var id: String
        public var title: String
        public var dates: String
        public var photo: Photo

        /// - Parameter photos: The first of them that's a picture and needs no
        ///   download stands for the memory. Nil when there's none.
        public init?(id: String, title: String, dates: String, photos: [Photo]) {
            guard let photo = photos.first(where: { $0.kind == .image && $0.widgetSize != nil }) else { return nil }
            self.id = id
            self.title = title
            self.dates = dates
            self.photo = photo
        }
    }
}

extension WidgetContent {
    /// The next memories for a widget, from now on. It ends with the last day
    /// that the app has left something for.
    public func memories(from start: Date, count: Int, calendar: Calendar = .current) -> [(date: Date, memory: WidgetMemory)] {
        var result: [(date: Date, memory: WidgetMemory)] = []
        var date = start
        while result.count < count, let memories = memories?[WidgetMemory.day(date, calendar: calendar)], !memories.isEmpty {
            let part = calendar.component(.hour, from: date) / WidgetMemory.hours
            // The best one comes in the morning, and the last one at night.
            result.append((date, memories[(part + WidgetMemory.perDay - 1) % WidgetMemory.perDay % memories.count]))
            let hour = (part + 1) % WidgetMemory.perDay * WidgetMemory.hours
            guard let next = calendar.nextDate(after: date, matching: DateComponents(hour: hour), matchingPolicy: .nextTime)
            else { break }
            date = next
        }
        return result
    }
}
