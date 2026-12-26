import SwiftUI

/// How large the tiles of a grid are. In a wide window, they keep their size, and
/// another one comes when there's room for it. On a narrow page, they stretch to
/// fill the width.
struct TileSize {
    var width: CGFloat = 124
    /// How wide it is at least on a narrow page.
    var narrowest: CGFloat = 104
    /// How wide it is in a row on a narrow page, if not as in a wide window.
    var narrowRow: CGFloat?
    /// Nil for a square.
    var height: CGFloat?
    /// The room above its picture.
    var top: CGFloat = 0
    var radius: CGFloat = 14

    static let gap: CGFloat = 12
    static let margin: CGFloat = 16
    /// How much of the last tile in a row has to show, so that it looks as if
    /// there's more.
    static let peek: CGFloat = 20

    /// People and places.
    static let small = TileSize()
    static let album = TileSize(width: 168)
    static let similar = TileSize(width: 140, narrowest: 150, top: 12, radius: 12)
    static let memory = TileSize(width: 220, narrowest: 240, narrowRow: 264, height: 290, radius: 20)

    /// How many fit next to each other on a page with a margin on both sides.
    func columns(onPage page: CGFloat, isNarrow: Bool = false) -> Int {
        let tile = isNarrow ? narrowest : width
        return max(1, Int((page - 2 * Self.margin + Self.gap) / (tile + Self.gap)))
    }

    /// How many a row has next to each other when it goes past the edge of the
    /// page: those that fit, and one more that's cut off there. A tile that ends
    /// just before the edge stays whole.
    func columns(inRowOn page: CGFloat) -> Int {
        max(1, Int((page - Self.margin - Self.peek) / (width + Self.gap))) + 1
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

/// Tiles from a page with more of them, in one or two rows. They go a little past
/// the edge of the page and scroll sideways, and the last one leads to the rest.
struct TileRow<Tiles: View>: View {
    @Environment(\.horizontalSizeClass) private var width
    let title: String
    let link: Route
    var size = TileSize.small
    var rows = 1
    /// Whether all tiles are there to scroll to, not only as many as fit.
    var hasAllReady = false
    /// How many tiles there are for this row.
    let ready: Int
    /// How many there are on the page behind the link.
    let total: Int
    /// The first tiles, as many as it's asked for.
    @ViewBuilder let tiles: (Int) -> Tiles

    /// Nil until the width is known.
    @State private var columns: Int?

    /// How many tiles there are at least to scroll to on a narrow page, where
    /// only a few fit.
    private static var narrowRoom: Int { 13 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TileRowTitle(title: title, link: link)
            if let room {
                let shown = TileSize.shown(ready, of: total, room: room)
                ScrollView(.horizontal) {
                    Group {
                        if rows == 1 {
                            LazyHStack(alignment: .top, spacing: TileSize.gap) {
                                Group { content(shown) }.frame(width: tileWidth)
                            }
                        } else {
                            TileColumns(rows: rows, width: tileWidth) { content(shown) }
                        }
                    }
                    .padding(.horizontal, TileSize.margin)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .onGeometryChange(for: Int.self) { [size] in
            size.columns(inRowOn: $0.size.width)
        } action: {
            columns = $0
        }
    }

    /// The room for tiles, with the one that leads to the rest.
    private var room: Int? {
        if hasAllReady { return ready + 1 }
        if width == .compact { return (Self.narrowRoom + rows - 1) / rows * rows }
        return columns.map { $0 * rows }
    }

    private var tileWidth: CGFloat { width == .compact ? size.narrowRow ?? size.width : size.width }

    @ViewBuilder private func content(_ shown: Int) -> some View {
        tiles(shown)
        if shown < total {
            NavigationLink(value: link) { ShowAllTile(what: title, size: size) }
        }
    }
}

/// Puts tiles of one width below each other, then into the next column. So
/// another column at the end moves none of those before it.
private struct TileColumns: Layout {
    let rows: Int
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let columns = (subviews.count + rows - 1) / rows, filled = min(rows, subviews.count)
        return CGSize(
            width: max(0, CGFloat(columns) * (width + TileSize.gap) - TileSize.gap),
            height: max(0, CGFloat(filled) * (height(of: subviews) + TileSize.gap) - TileSize.gap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let height = height(of: subviews)
        for (index, tile) in subviews.enumerated() {
            let place = CGPoint(
                x: bounds.minX + CGFloat(index / rows) * (width + TileSize.gap),
                y: bounds.minY + CGFloat(index % rows) * (height + TileSize.gap))
            tile.place(at: place, proposal: ProposedViewSize(width: width, height: nil))
        }
    }

    /// The highest tile's, so that the rows are straight.
    private func height(of tiles: Subviews) -> CGFloat {
        tiles.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
    }
}
