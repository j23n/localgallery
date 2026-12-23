import SwiftUI
import WidgetKit

/// What a widget with a photo shows at one time.
struct PhotoEntry: TimelineEntry {
    enum Content {
        /// - Parameter jpeg: Decoded only when it's drawn, because a widget
        ///   gets little memory.
        case photo(jpeg: Data, title: String?, detail: String?)
        case message(String, symbol: String)
        case placeholder
    }

    var date: Date
    var content: Content
    var link: URL?

    /// A drawn photo for the gallery of widgets, which shows none of the
    /// person's.
    static func sample(title: String, detail: String?, size: CGSize) -> PhotoEntry {
        guard let url = Bundle.main.url(forResource: "lake", withExtension: "jpg"),
            let data = try? Data(contentsOf: url),
            let jpeg = WidgetPicture.cropped(data, toFill: size)
        else { return PhotoEntry(date: .now, content: .placeholder) }
        return PhotoEntry(date: .now, content: .photo(jpeg: jpeg, title: title, detail: detail))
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
        case .photo(let jpeg, let title, let detail):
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
                    .overlay(alignment: .bottom) { PhotoCaption(title: title, detail: detail) }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        Text(["Photo", title, detail].compactMap { $0 }.joined(separator: ", ")))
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

/// What the photo is from and when, in white over its lower edge.
private struct PhotoCaption: View {
    @Environment(\.widgetFamily) private var family
    let title: String?
    let detail: String?

    var body: some View {
        if title != nil || detail != nil {
            VStack(alignment: .leading, spacing: 1) {
                if let title {
                    Text(title).font(.system(titleStyle, design: .serif)).italic().lineLimit(1)
                }
                if let detail { Text(detail).font(.caption2.weight(.medium)).lineLimit(1) }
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
}
