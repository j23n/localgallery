import GalleryModel
import GalleryWidgets
import SwiftUI
import WidgetKit

/// One photo that fills the widget, a new one every hour.
struct PhotoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: PhotoWidgetIntent.kind, intent: PhotoWidgetIntent.self, provider: PhotoProvider()
        ) { entry in
            PhotoWidgetView(entry: entry)
        }
        .configurationDisplayName("Photos")
        .description("A photo from your library, an album, a person or a tag. A new one every hour.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

struct PhotoEntry: TimelineEntry {
    enum Content {
        /// - Parameter jpeg: Decoded only when it's drawn, because a widget
        ///   gets little memory.
        case photo(jpeg: Data, title: String?, taken: CaptureDate?)
        case message(String, symbol: String)
        case placeholder
    }

    var date: Date
    var content: Content
    var link: URL?
}

struct PhotoProvider: AppIntentTimelineProvider {
    /// Each picture counts toward what WidgetKit takes at once.
    private static let hours = 8

    func placeholder(in context: Context) -> PhotoEntry { PhotoEntry(date: .now, content: .placeholder) }

    func snapshot(for intent: PhotoWidgetIntent, in context: Context) async -> PhotoEntry {
        // The gallery of widgets shows a drawn photo, not one of the person's.
        if context.isPreview { return Self.sample(size: context.displaySize) }
        return Self.entries(for: intent, size: context.displaySize, hours: 1)[0]
    }

    func timeline(for intent: PhotoWidgetIntent, in context: Context) async -> Timeline<PhotoEntry> {
        let entries = Self.entries(for: intent, size: context.displaySize, hours: Self.hours)
        // The app says when there's something new. This is for the next hours,
        // or for a device that was still locked after it started.
        let last = entries.last?.date ?? .now
        return Timeline(entries: entries, policy: .after(last.addingTimeInterval(3600)))
    }

    /// At least one.
    private static func entries(for intent: PhotoWidgetIntent, size: CGSize, hours: Int) -> [PhotoEntry] {
        let id = intent.choiceID
        func message(_ text: String, _ symbol: String) -> [PhotoEntry] {
            [PhotoEntry(date: .now, content: .message(text, symbol: symbol), link: WidgetLink(choice: id).url)]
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
        let entries = content.hours(of: id, from: .now, count: hours).compactMap { hour -> PhotoEntry? in
            guard let data = try? store.picture(of: hour.photo),
                let jpeg = WidgetPicture.cropped(data, toFill: size)
            else { return nil }
            let title = choice.kind == .all ? nil : choice.name
            return PhotoEntry(
                date: hour.date,
                content: .photo(
                    jpeg: jpeg, title: intent.showsCaption ? title : nil,
                    taken: intent.showsCaption ? hour.photo.taken : nil),
                link: WidgetLink(choice: id, photo: hour.photo.id).url)
        }
        return entries.isEmpty ? message("Open LocalGallery to load \(choice.name).", "photo.on.rectangle") : entries
    }

    private static func sample(size: CGSize) -> PhotoEntry {
        guard let url = Bundle.main.url(forResource: "lake", withExtension: "jpg"),
            let data = try? Data(contentsOf: url),
            let jpeg = WidgetPicture.cropped(data, toFill: size)
        else { return PhotoEntry(date: .now, content: .placeholder) }
        return PhotoEntry(date: .now, content: .photo(jpeg: jpeg, title: "Eibsee", taken: nil))
    }
}

struct PhotoWidgetView: View {
    let entry: PhotoEntry

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(Design.grouped, for: .widget)
            .widgetURL(entry.link)
    }

    @ViewBuilder private var content: some View {
        switch entry.content {
        case .photo(let jpeg, let title, let taken):
            // Not in the container's background, which goes away on a tinted
            // or clear home screen.
            if let image = WidgetPicture.image(jpeg) {
                Color.clear
                    .overlay {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .widgetAccentedRenderingMode(.fullColor)
                            .scaledToFill()
                    }
                    .clipped()
                    .overlay(alignment: .bottom) { PhotoCaption(title: title, taken: taken) }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        Text(["Photo", title, taken.map(PhotoCaption.day)].compactMap { $0 }.joined(separator: ", ")))
            }
        case .message(let text, let symbol):
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Design.accentText)
                Text(text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Design.ink)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .padding(14)
        case .placeholder:
            Image(systemName: "photo").font(.title).foregroundStyle(Design.ink3)
        }
    }
}

/// What the photo is from and when it was taken, in white over its lower edge.
private struct PhotoCaption: View {
    @Environment(\.widgetFamily) private var family
    let title: String?
    let taken: CaptureDate?

    var body: some View {
        if title != nil || taken != nil {
            VStack(alignment: .leading, spacing: 1) {
                if let title {
                    Text(title).font(.system(titleStyle, design: .serif)).italic().lineLimit(1)
                }
                if let taken { Text(Self.day(taken)).font(.caption2.weight(.medium)).lineLimit(1) }
            }
            .minimumScaleFactor(0.8)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .padding(.top, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
    }

    private var titleStyle: Font.TextStyle { family == .systemSmall ? .headline : .title3 }

    /// The day where the photo was taken.
    static func day(_ taken: CaptureDate) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = taken.timeZone
        return taken.date.formatted(style)
    }
}
