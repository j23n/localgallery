import SwiftUI

/// How large the tiles of a grid are. In a wide window, they keep their size, and
/// another one comes when there's room for it. On a narrow page, they stretch to
/// fill the width.
struct TileSize {
    var width: CGFloat = 124
    /// How wide it is at least on a narrow page.
    var narrowest: CGFloat = 104
    /// How wide it is in a row that scrolls sideways, if not as in a wide window.
    var scrolling: CGFloat?
    /// Nil for a square.
    var height: CGFloat?
    /// The room above its picture.
    var top: CGFloat = 0
    var radius: CGFloat = 14

    static let gap: CGFloat = 12
    static let margin: CGFloat = 16

    /// People and places.
    static let small = TileSize()
    static let album = TileSize(width: 168)
    static let similar = TileSize(width: 140, narrowest: 150, top: 12, radius: 12)
    static let memory = TileSize(width: 220, narrowest: 240, scrolling: 264, height: 290, radius: 20)

    /// How many fit next to each other on a page with a margin on both sides.
    func columns(onPage page: CGFloat, isNarrow: Bool = false) -> Int {
        let tile = isNarrow ? narrowest : width
        return max(1, Int((page - 2 * Self.margin + Self.gap) / (tile + Self.gap)))
    }

    /// How many of the `ready` tiles go into the room for `room` of them. When
    /// they aren't all of `total`, the last place stays free for `ShowAllTile`.
    static func shown(_ ready: Int, of total: Int, room: Int) -> Int {
        let fitting = min(ready, room)
        return fitting < total ? min(ready, room - 1) : fitting
    }
}

extension View {
    /// Keeps count of how many tiles fit next to each other on this page.
    func countsTiles(_ size: TileSize, _ columns: Binding<Int?>) -> some View {
        modifier(TileCounter(size: size, columns: columns))
    }
}

private struct TileCounter: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    let size: TileSize
    @Binding var columns: Int?

    func body(content: Content) -> some View {
        let isNarrow = width == .compact
        content
            // Never wider than the page. Otherwise the tiles that are there would
            // keep it wide when the window gets narrower.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Int.self) { [size] in
                size.columns(onPage: $0.size.width, isNarrow: isNarrow)
            } action: {
                columns = $0
            }
    }
}

/// Tiles of one size, from the left.
struct TileGrid<Tiles: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    var size = TileSize.small
    /// How many are next to each other, or nil for as many as fit.
    var columns: Int?
    /// The room between two rows.
    var spacing = TileSize.gap
    @ViewBuilder let tiles: Tiles

    var body: some View {
        LazyVGrid(columns: items, alignment: .leading, spacing: spacing) { tiles }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var items: [GridItem] {
        let isNarrow = width == .compact
        func item(_ size: GridItem.Size) -> GridItem { GridItem(size, spacing: TileSize.gap, alignment: .top) }
        if let columns {
            return Array(repeating: item(isNarrow ? .flexible() : .fixed(size.width)), count: columns)
        }
        return [
            item(
                .adaptive(
                    minimum: isNarrow ? size.narrowest : size.width, maximum: isNarrow ? .infinity : size.width))
        ]
    }
}

/// The last tile of a grid that doesn't show everything.
struct ShowAllTile: View {
    /// What there's more of, such as "People".
    let what: String
    var size = TileSize.small

    var body: some View {
        shape
            .overlay {
                Image(systemName: "square.grid.2x2").font(.title).foregroundStyle(Design.accentText).offset(y: -14)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show All").font(.subheadline.weight(.semibold))
                    Text(what).font(.caption).foregroundStyle(Design.ink2)
                }
                .lineLimit(1)
                .padding(size.height == nil ? 10 : 16)
            }
            .clipShape(.rect(cornerRadius: size.radius))
            .contentShape(.rect(cornerRadius: size.radius))
            .padding(.top, size.top)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var shape: some View {
        if let height = size.height {
            Design.grouped.frame(height: height)
        } else {
            Design.grouped.aspectRatio(1, contentMode: .fit)
        }
    }
}

/// A title over a row of tiles, with a link to the page that has all of them.
struct TileRowTitle: View {
    let title: String
    var link: Route?

    var body: some View {
        HStack {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            if let link {
                NavigationLink("Show All", value: link).font(.subheadline.weight(.medium))
                    .foregroundStyle(Design.accentText)
            }
        }
        .padding(.horizontal, TileSize.margin)
    }
}

/// One row of tiles from a page with more of them: as many as fit, or on a narrow
/// page, where that's only a few, some that scroll sideways.
struct TileRow<Tiles: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    let title: String
    let link: Route
    var size = TileSize.small
    /// How many tiles there are for this row.
    let ready: Int
    /// How many there are on the page behind the link.
    let total: Int
    /// The first tiles, as many as it's asked for.
    @ViewBuilder let tiles: (Int) -> Tiles

    /// Nil until the width is known.
    @State private var columns: Int?

    /// How many tiles a row that scrolls has at most, with the last one.
    private static var most: Int { 13 }

    var body: some View {
        let scrolls = width == .compact
        let shown = TileSize.shown(ready, of: total, room: scrolls ? Self.most : columns ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            // The last tile is out of sight in a row that scrolls.
            TileRowTitle(title: title, link: scrolls || shown >= total ? link : nil)
            if scrolls {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: TileSize.gap) {
                        Group { content(shown) }.frame(width: size.scrolling ?? size.width)
                    }
                    .padding(.horizontal, TileSize.margin)
                }
                .scrollIndicators(.never)
            } else if let columns {
                TileGrid(size: size, columns: columns) { content(shown) }
                    .padding(.horizontal, TileSize.margin)
            }
        }
        .countsTiles(size, $columns)
    }

    @ViewBuilder private func content(_ shown: Int) -> some View {
        tiles(shown)
        if shown < total {
            NavigationLink(value: link) { ShowAllTile(what: title, size: size) }
        }
    }
}
