import GalleryModel
import GalleryWidgets
import SwiftUI
import WidgetKit

/// One photo that fills the widget, a new one every hour.
struct PhotoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: WidgetKind.photos, intent: PhotoWidgetIntent.self, provider: PhotoProvider()
        ) { entry in
            PhotoWidgetView(entry: entry)
        }
        .configurationDisplayName("Photos")
        .description("A photo from your library, an album, a person or a tag. A new one every hour.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct PhotoProvider: AppIntentTimelineProvider {
    /// Each picture counts toward what WidgetKit takes at once.
    private static let hours = 8

    func placeholder(in context: Context) -> PhotoEntry { PhotoEntry(date: .now, content: .placeholder) }

    func snapshot(for intent: PhotoWidgetIntent, in context: Context) async -> PhotoEntry {
        // The gallery of widgets shows a drawn photo, not one of the person's.
        if context.isPreview { return .sample(title: "Eibsee", detail: nil, size: context.displaySize) }
        return Self.entries(for: intent, in: context, hours: 1)[0]
    }

    func timeline(for intent: PhotoWidgetIntent, in context: Context) async -> Timeline<PhotoEntry> {
        let entries = Self.entries(for: intent, in: context, hours: Self.hours)
        // The app says when there's something new. This is for the next hours,
        // or for a device that was still locked after it started.
        let last = entries.last?.date ?? .now
        return Timeline(entries: entries, policy: .after(last.addingTimeInterval(3600)))
    }

    /// At least one.
    private static func entries(for intent: PhotoWidgetIntent, in context: Context, hours: Int) -> [PhotoEntry] {
        let id = intent.choiceID
        func message(_ text: String, _ symbol: String) -> [PhotoEntry] {
            [PhotoEntry(date: .now, content: .message(text, symbol: symbol), link: WidgetLink.photos(of: id).url)]
        }
        guard let store = try? WidgetPlace.current?.store(), let content = store.content() else {
            return message("Open LocalGallery to see your photos here.", "photo.on.rectangle")
        }
        guard let choice = content.choices.first(where: { $0.id == id }) else {
            return message(
                "This isn’t in your library anymore. Edit the widget to choose something else.",
                "photo.badge.exclamationmark")
        }
        guard let photos = content.photos[id] else {
            return message("Open LocalGallery to load \(choice.name).", "photo.on.rectangle")
        }
        guard !photos.isEmpty else { return message("No photos in \(choice.name)", "photo") }
        let shift = shift(of: context.family)
        let entries = content.hours(of: id, from: .now, count: hours, shift: shift).compactMap { hour -> PhotoEntry? in
            guard let data = try? store.picture(of: hour.photo),
                let jpeg = WidgetPicture.cropped(data, toFill: context.displaySize)
            else { return nil }
            return PhotoEntry(
                date: hour.date,
                content: .photo(
                    jpeg: jpeg, title: intent.showsCaption && choice.kind != .all ? choice.name : nil,
                    detail: intent.showsCaption ? hour.photo.taken.map(day) : nil),
                link: WidgetLink.photos(of: id, photo: hour.photo.id).url)
        }
        return entries.isEmpty ? message("Open LocalGallery to load \(choice.name).", "photo.on.rectangle") : entries
    }

    /// Widgets of different sizes next to each other show different photos.
    private static func shift(of family: WidgetFamily) -> Int {
        switch family {
        case .systemMedium: 1
        case .systemLarge: 2
        case .systemExtraLarge: 3
        default: 0
        }
    }

    /// The day where the photo was taken.
    private static func day(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }
}
