import GalleryWidgets
import SwiftUI
import WidgetKit

/// The day's memories, one at a time.
struct MemoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.memories, provider: MemoryProvider()) { entry in
            PhotoWidgetView(entry: entry)
        }
        .configurationDisplayName("Memories")
        .description("Trips, busy days and this day in earlier years.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct MemoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> PhotoEntry { PhotoEntry(date: .now, content: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (PhotoEntry) -> Void) {
        completion(
            context.isPreview
                ? .sample(title: "Grainau in October", detail: "Oct 9 – 12, 2026", size: context.displaySize)
                : Self.entries(size: context.displaySize, count: 1)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PhotoEntry>) -> Void) {
        let entries = Self.entries(size: context.displaySize, count: WidgetMemory.perDay)
        // The last one stays until the next is due, at most a quarter of a day.
        let last = entries.last?.date ?? .now
        completion(Timeline(entries: entries, policy: .after(last.addingTimeInterval(6 * 3600))))
    }

    /// At least one.
    private static func entries(size: CGSize, count: Int) -> [PhotoEntry] {
        func message(_ text: String) -> [PhotoEntry] {
            [PhotoEntry(date: .now, content: .message(text, symbol: "sparkles.rectangle.stack"))]
        }
        guard let store = try? WidgetPlace.current?.store(), let content = store.content(), let days = content.memories,
            // A device that hasn't run the app for a week.
            days[WidgetMemory.day(.now)] != nil || days.isEmpty
        else { return message("Open LocalGallery to see your memories here.") }
        let entries = content.memories(from: .now, count: count).compactMap { date, memory -> PhotoEntry? in
            guard let data = try? store.picture(of: memory.photo),
                let jpeg = WidgetPicture.cropped(data, toFill: size)
            else { return nil }
            return PhotoEntry(
                date: date, content: .photo(jpeg: jpeg, title: memory.title, detail: memory.dates),
                link: WidgetLink.memory(memory.id).url)
        }
        return entries.isEmpty ? message("No memories yet. They come with more photos.") : entries
    }
}
