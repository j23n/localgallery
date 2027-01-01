import GalleryModel
import SwiftUI

/// Photos under one title.
struct GridBlock: Identifiable {
    let id: String
    var title: String?
    var photos: [Photo]
}

/// A scrolling grid of photos, in months or as one block.
struct PhotoGrid<Header: View>: View {
    let blocks: [GridBlock]
    let source: PhotoSource
    /// Nil opens a photo; otherwise a tap picks it.
    @Binding var selection: Set<EntityID>?
    @ViewBuilder var header: Header

    @Environment(LibraryModel.self) private var library
    @AppStorage("gridCell") private var cell: Double = PhotoCell.standard
    @State private var cellAtStart: Double?
    @State private var menu = PhotoMenu()
    #if os(macOS)
        /// Together with the scroll bar.
        @State private var width: CGFloat?
        @State private var bar = NSScroller.preferredScrollerStyle
    #endif

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                ForEach(blocks) { block in
                    if let title = block.title {
                        HStack(alignment: .firstTextBaseline) {
                            Text(title).font(.headline)
                            Spacer()
                            Text(Words.photos(block.photos.count)).font(.caption).foregroundStyle(Design.ink2)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)
                    }
                    let columns = [GridItem(.adaptive(minimum: cell), spacing: PhotoCell.gap)]
                    LazyVGrid(columns: columns, spacing: PhotoCell.gap) {
                        ForEach(block.photos) { photo in item(photo) }
                    }
                    .padding(.horizontal, PhotoCell.margin)
                    .padding(.top, block.title == nil ? PhotoCell.margin : 0)
                }
            }
            .padding(.bottom, 24)
            #if os(macOS)
                .frame(width: widthBesideBar)
                .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
        #if os(macOS)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // Also shortly after the start, when the system has found the mouse.
            .onReceive(
                NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)
            ) { _ in bar = NSScroller.preferredScrollerStyle }
        #endif
        // Another order starts at the top.
        .id(library.order(of: source))
        .background(Design.background)
        .photoMenuSheets(menu)
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = cellAtStart ?? cell
                    cellAtStart = start
                    cell = min(260, max(64, start * value.magnification))
                }
                .onEnded { _ in cellAtStart = nil }
        )
    }

    #if os(macOS)
        /// With a mouse, the scroll bar takes room. It narrows the cells, and if the
        /// lower grid then fits, the bar goes, the cells grow, and it comes back,
        /// until the app crashes. So its room always stays free.
        private var widthBesideBar: CGFloat? {
            guard let width, bar == .legacy else { return nil }
            return max(0, width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: bar))
        }
    #endif

    @ViewBuilder private func item(_ photo: Photo) -> some View {
        if selection != nil {
            let isPicked = selection?.contains(photo.id) ?? false
            Button {
                if isPicked { selection?.remove(photo.id) } else { selection?.insert(photo.id) }
            } label: {
                GridCell(photo: photo)
                    .overlay {
                        if isPicked { Rectangle().strokeBorder(Design.accent, lineWidth: 4) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(isPicked ? Design.ink : .white, isPicked ? Design.accent : .white)
                            .font(.title3)
                            .shadow(radius: 2)
                            .padding(6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        } else {
            NavigationLink(value: Route.photo(photo.id, source)) { GridCell(photo: photo) }
                .buttonStyle(.plain)
                .photoMenu(photo, in: source, menu)
        }
    }
}

private struct GridCell: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo

    var body: some View {
        ThumbView(photo: photo)
            .overlay(alignment: .topTrailing) {
                if library.state.reviews.contains(where: { $0.photo == photo.id }) {
                    badge("square.on.square").background(Design.accent, in: .circle).foregroundStyle(Design.ink)
                        .padding(5)
                } else if photo.isFavorite {
                    badge("heart.fill").background(.black.opacity(0.45), in: .circle).foregroundStyle(.white)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if photo.kind == .video {
                    Text(Duration.seconds(photo.duration ?? 0).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                } else if photo.playsLive {
                    Image(systemName: "livephoto")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
    }

    private var label: String {
        var parts = [Words.kind(photo)]
        if !photo.caption.isEmpty { parts.append(photo.caption) }
        if let taken = photo.taken { parts.append(Words.day(taken)) }
        if photo.isFavorite { parts.append("favorite") }
        return parts.joined(separator: ", ")
    }
}

/// How large the grid's cells are until someone pinches it.
private enum PhotoCell {
    #if os(macOS)
        static let standard: Double = 136
        static let margin: CGFloat = 16
        static let gap: CGFloat = 4
    #else
        static let standard: Double = 110
        static let margin: CGFloat = 0
        static let gap: CGFloat = 2
    #endif
}
