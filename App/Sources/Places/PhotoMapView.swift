import GalleryModel
import GalleryPlaces
import SwiftUI

/// All photos on a map that fills the screen or the window. Those close
/// together share a pin, which opens them.
///
/// Apple sends the map, and so learns the area. That's why nothing shows it
/// before the person asks for it.
struct PhotoMapView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    @Environment(\.dismiss) private var dismiss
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
                .ignoresSafeArea()
            } else if library.places.isLoaded {
                NoPlaces()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
        .overlay(alignment: .top) { bar }
        .navigationTitle("Map")
        .withoutBars(isOnTop: path.isMapOnTop)
    }

    private var bar: some View {
        ZStack {
            VStack(spacing: 0) {
                Text(found?.name ?? "Places").font(.subheadline.weight(.semibold))
                Text(Words.photos(found?.photos.count ?? library.places.count)).font(.caption)
                    .foregroundStyle(Design.ink2)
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
                #if os(macOS)
                    Spacer()
                #endif
                RoundButton(title: "Close", symbol: "xmark") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                #if os(iOS)
                    Spacer()
                #endif
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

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
