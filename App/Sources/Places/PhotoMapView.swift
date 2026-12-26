import GalleryModel
import GalleryPlaces
import SwiftUI

/// All photos on a map. Those close together share a pin, which opens them. The
/// map fills an iPhone's screen. On the Mac and iPad, it's next to the sidebar.
///
/// Apple sends the map, and so learns the area. That's why nothing shows it
/// before the person asks for it.
struct PhotoMapView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    @Environment(\.displayScale) private var scale
    /// Whose photos the map starts with; nil for all.
    let place: PhotoPlace.ID?

    var body: some View {
        Group {
            if let area {
                PinMap(
                    area: area, places: { places }, map: library.places.map, version: library.places.version,
                    photos: library.index.photos, pictures: library.pictures, scale: scale, open: open
                )
                .ignoresSafeArea(edges: Self.edges)
            } else if library.places.isLoaded {
                NoPlaces()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
        .navigationTitle(title)
        .navigationSubtitle(count)
        .inlineTitle()
        .modifier(WholeScreen(title: title, count: count))
    }

    /// Where the map goes on behind the bars. The Mac's title bar has nothing
    /// behind its text, which would be hard to read over a map.
    private static var edges: Edge.Set {
        #if os(macOS)
            .bottom
        #else
            LibraryView.hasSidebar ? .vertical : .all
        #endif
    }

    private var title: String { found?.name ?? "Places" }
    private var count: String { Words.photos(found?.photos.count ?? library.places.count) }

    private func open(_ spot: PhotoSpot) {
        path.open(spot.photos.count == 1 ? .photo(spot.id, .spot(spot)) : .grid(.spot(spot)))
    }

    private var found: PhotoPlace? { place.flatMap { library.places.found[$0] } }

    private var area: MapArea? {
        // The one around all photos is there already.
        found == nil ? library.places.area : MapArea(around: places)
    }

    private var places: [Place] {
        if let photos = found?.photos { return photos.compactMap { library.index.photos[$0]?.place } }
        return library.index.grid.compactMap(\.place).filter(PhotoMap.isOnMap)
    }
}

/// Leaves the whole screen of an iPhone to the map, with a button and a title
/// floating over it.
private struct WholeScreen: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let count: String

    func body(content: Content) -> some View {
        #if os(iOS)
            if LibraryView.hasSidebar {
                content
            } else {
                content
                    .overlay(alignment: .top) { bar }
                    .toolbarVisibility(.hidden, for: .navigationBar, .tabBar)
            }
        #else
            content
        #endif
    }

    #if os(iOS)
        private var bar: some View {
            ZStack {
                VStack(spacing: 0) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(count).font(.caption).foregroundStyle(Design.ink2)
                }
                .lineLimit(1)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                // Off the button beside it.
                .padding(.horizontal, 56)
                HStack {
                    RoundButton(title: "Close", symbol: "xmark") { dismiss() }
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    #endif
}
