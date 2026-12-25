import SwiftUI

/// The tiles of a grid, which has as many next to each other as its width allows.
struct TileSize {
    /// The narrowest that a tile in a grid can be.
    let minimum: CGFloat
    /// How wide it is in a row that scrolls sideways.
    var width: CGFloat = 124
    /// Nil for a square.
    var height: CGFloat?
    /// The room above its picture.
    var top: CGFloat = 0
    var radius: CGFloat = 14

    static let gap: CGFloat = 12
    static let margin: CGFloat = 16

    /// People and places on their own pages.
    static let page = TileSize(minimum: 104)
    /// People and places in Collections.
    static let small = TileSize(minimum: 112)
    static let album = TileSize(minimum: 150, width: 168)
    static let similar = TileSize(minimum: 124, width: 140, top: 12, radius: 12)
    static let memory = TileSize(minimum: 210, width: 264, height: 290, radius: 20)

    /// How many fit next to each other on a page with a margin on both sides.
    func columns(onPage width: CGFloat) -> Int {
        max(1, Int((width - 2 * Self.margin + Self.gap) / (minimum + Self.gap)))
    }

    static func grid(_ columns: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: columns)
    }

    /// How many of the `ready` tiles go into the room for `room` of them. When
    /// they aren't all of `total`, the last place stays free for `ShowAllTile`.
    static func shown(_ ready: Int, of total: Int, room: Int) -> Int {
        let fitting = min(ready, room)
        return fitting < total ? min(ready, room - 1) : fitting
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

/// One row of tiles from a page with more of them. It fills the width, and
/// scrolls sideways where only a few would fit.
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
                        Group { content(shown) }.frame(width: size.width)
                    }
                    .padding(.horizontal, TileSize.margin)
                }
                .scrollIndicators(.never)
            } else if let columns {
                LazyVGrid(columns: TileSize.grid(columns), spacing: TileSize.gap) { content(shown) }
                    .padding(.horizontal, TileSize.margin)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Int.self) { [size] in
            size.columns(onPage: $0.size.width)
        } action: {
            columns = $0
        }
    }

    @ViewBuilder private func content(_ shown: Int) -> some View {
        tiles(shown)
        if shown < total {
            NavigationLink(value: link) { ShowAllTile(what: title, size: size) }
        }
    }
}
