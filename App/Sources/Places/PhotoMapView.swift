import GalleryModel
import GalleryPlaces
import MapKit
import SwiftUI

/// All photos on a map. Those close together share a pin, which opens them.
///
/// Apple sends the map, and so learns the area. That's why nothing shows it
/// before the person asks for it.
struct PhotoMapView: View {
    @Environment(LibraryModel.self) private var library
    /// Whose photos the map starts with; nil for all.
    let place: PhotoPlace.ID?

    var body: some View {
        Group {
            if let area {
                PinMap(area: area, places: { places })
            } else if library.places.isLoaded {
                NoPlaces().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Design.background)
        .navigationTitle("Map")
        .inlineTitle()
    }

    private var area: MapArea? {
        // The one around all photos is there already.
        place.flatMap { library.places.found[$0] } == nil ? library.places.area : MapArea(around: places)
    }

    private var places: [Place] {
        if let photos = place.flatMap({ library.places.found[$0] })?.photos {
            return photos.compactMap { library.index.photos[$0]?.place }
        }
        return library.index.grid.compactMap(\.place).filter(PhotoMap.isOnMap)
    }
}

private struct PinMap: View {
    /// What the pins on the map are for. It's larger than what shows, so that
    /// they're there already when the map moves.
    private struct Wanted: Equatable {
        var level: Int
        var area: MapArea
    }

    private struct Work: Equatable {
        var wanted: Wanted?
        var version: Int
    }

    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    /// What to show at first, and the places in it.
    let area: MapArea
    let places: () -> [Place]
    @State private var camera: MapCameraPosition
    /// Whether the map is where it starts. After that, only the person moves it.
    @State private var hasStarted = false
    @State private var wanted: Wanted?
    @State private var spots: [PhotoSpot] = []

    init(area: MapArea, places: @escaping () -> [Place]) {
        self.area = area
        self.places = places
        _camera = State(initialValue: .region(MKCoordinateRegion(area.padded())))
    }

    var body: some View {
        GeometryReader { space in
            // North stays up and the map flat, so that its width says how far it's zoomed in.
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                ForEach(spots) { spot in
                    Annotation("", coordinate: CLLocationCoordinate2D(spot.place)) {
                        // The map hosts its pins apart from the views around it.
                        SpotPin(spot: spot, path: path).environment(library)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControls {
                MapScaleView()
                #if os(macOS)
                    MapZoomStepper()
                #endif
            }
            .onMapCameraChange(frequency: .continuous) { context in
                look(at: MapArea(context.region), width: space.size.width)
                start(from: MapArea(context.region), in: space)
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                start(from: MapArea(context.region), in: space)
                hasStarted = true
            }
        }
        .task(id: Work(wanted: wanted, version: library.places.version)) {
            guard let wanted else { return }
            let found = await library.places.map.spots(level: wanted.level, in: wanted.area)
            if !Task.isCancelled { spots = found }
        }
    }

    /// MapKit doesn't zoom out to the whole world. When the photos are too far
    /// apart for it, the map would start between them, on an ocean maybe. It
    /// goes to where most of them are instead.
    private func start(from shown: MapArea, in space: GeometryProxy) {
        guard !hasStarted, space.size.width > 0, space.size.height > 0 else { return }
        // The map goes on behind the sidebar and the bars.
        let insets = space.safeAreaInsets
        let width = shown.width * space.size.width / (space.size.width + insets.leading + insets.trailing)
        let height = shown.height * space.size.height / (space.size.height + insets.top + insets.bottom)
        guard !MapArea(center: shown.center, height: height, width: width).fits(area) else { return }
        hasStarted = true
        if let most = MapArea(aroundMost: places(), height: height * 0.75, width: width * 0.75) {
            camera = .region(MKCoordinateRegion(most.padded()))
        }
    }

    private func look(at area: MapArea, width: CGFloat) {
        guard width > 0 else { return }
        let level = area.level(points: width, distance: SpotPin.distance)
        if let wanted, wanted.level == level, wanted.area.contains(area) { return }
        wanted = Wanted(level: level, area: area.widened())
    }
}

/// The newest photo of a spot, and how many there are.
private struct SpotPin: View {
    /// The least distance between two pins.
    static let distance = 72.0
    private static let side: CGFloat = 54

    @Environment(LibraryModel.self) private var library
    let spot: PhotoSpot
    let path: ScreenPath

    var body: some View {
        if let photo = library.index.photos[spot.id] {
            Button {
                path.open(spot.photos.count == 1 ? .photo(photo.id, .spot(spot)) : .grid(.spot(spot)))
            } label: {
                ThumbView(photo: photo, radius: 9)
                    .frame(width: Self.side, height: Self.side)
                    .padding(3)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .overlay(alignment: .topTrailing) {
                        if spot.photos.count > 1 { count.offset(x: 8, y: -8) }
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Words.photos(spot.photos.count)), \(Words.place(spot.place))")
        }
    }

    private var count: some View {
        Text(spot.photos.count.formatted(.number.notation(.compactName)))
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Design.ink)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(Design.accent, in: .capsule)
    }
}

extension CLLocationCoordinate2D {
    init(_ place: Place) { self.init(latitude: place.latitude, longitude: place.longitude) }
}

extension MKCoordinateRegion {
    init(_ area: MapArea) {
        self.init(
            center: CLLocationCoordinate2D(area.center),
            span: MKCoordinateSpan(latitudeDelta: area.height, longitudeDelta: area.width))
    }
}

extension MapArea {
    init(_ region: MKCoordinateRegion) {
        self.init(
            center: Place(latitude: region.center.latitude, longitude: region.center.longitude),
            height: region.span.latitudeDelta, width: region.span.longitudeDelta)
    }
}
