import GalleryModel
import GalleryPlaces
import MapKit
import SwiftUI

/// Apple's map with the photos as pins. MapKit's own view shows them, because
/// SwiftUI's map lays all pins out again in each frame while it moves.
struct PinMap {
    /// What to show at first, and the places in it.
    let area: MapArea
    let places: () -> [Place]
    let map: PhotoMap
    /// Another one for each new `map`.
    let version: Int
    let photos: [EntityID: Photo]
    let pictures: PictureCache
    let scale: CGFloat
    let open: (PhotoSpot) -> Void

    @MainActor func makeCoordinator() -> PinKeeper { PinKeeper(self) }

    @MainActor private func makeMap(_ keeper: PinKeeper) -> MKMapView {
        let view = SizedMapView()
        let style = MKStandardMapConfiguration(elevationStyle: .flat)
        style.pointOfInterestFilter = .excludingAll
        view.preferredConfiguration = style
        // North stays up and the map flat, so that its width says how far it's zoomed in.
        view.isRotateEnabled = false
        view.isPitchEnabled = false
        view.showsCompass = false
        #if os(macOS)
            view.showsZoomControls = true
        #endif
        view.delegate = keeper
        view.onFirstSize = { [weak keeper, weak view] in if let view { keeper?.begin(view) } }
        return view
    }
}

#if os(macOS)
    extension PinMap: NSViewRepresentable {
        func makeNSView(context: Context) -> MKMapView { makeMap(context.coordinator) }
        func updateNSView(_ view: MKMapView, context: Context) { context.coordinator.update(self, view) }
        static func dismantleNSView(_ view: MKMapView, coordinator: PinKeeper) { coordinator.stop() }
    }
#else
    extension PinMap: UIViewRepresentable {
        func makeUIView(context: Context) -> MKMapView { makeMap(context.coordinator) }
        func updateUIView(_ view: MKMapView, context: Context) { context.coordinator.update(self, view) }
        static func dismantleUIView(_ view: MKMapView, coordinator: PinKeeper) { coordinator.stop() }
    }
#endif

/// Says when it has a size. Before that, it can't go to an area.
private final class SizedMapView: MKMapView {
    var onFirstSize: (() -> Void)?

    private func checkSize() {
        guard bounds.width > 0, bounds.height > 0, let onFirstSize else { return }
        self.onFirstSize = nil
        onFirstSize()
    }

    #if os(macOS)
        override func layout() {
            super.layout()
            checkSize()
        }
    #else
        override func layoutSubviews() {
            super.layoutSubviews()
            checkSize()
        }
    #endif
}

/// Keeps the pins that fit the part of the map that shows.
@MainActor
final class PinKeeper: NSObject, MKMapViewDelegate {
    /// What the pins on the map are for. It's larger than what shows, so that
    /// they're there already when the map moves.
    private struct Wanted: Equatable {
        var level: Int
        var area: MapArea
    }

    private var input: PinMap
    private var hasBegun = false
    /// Whether the map is where it starts. After that, only the person moves it.
    private var hasStarted = false
    private var wanted: Wanted?
    private var pins: [EntityID: PinAnnotation] = [:]
    private var search: Task<Void, Never>?

    init(_ input: PinMap) { self.input = input }

    func update(_ new: PinMap, _ view: MKMapView) {
        let isNew = new.version != input.version
        input = new
        if isNew { findPins(view) }
        // An edit gives a photo another picture.
        for annotation in pins.values {
            guard let pin = MapPin(annotation.pin.spot, new.photos), pin != annotation.pin else { continue }
            annotation.pin = pin
            draw(annotation, view)
        }
    }

    func stop() { search?.cancel() }

    // MARK: Where the map is

    func begin(_ view: MKMapView) {
        view.register(PinAnnotationView.self, forAnnotationViewWithReuseIdentifier: PinAnnotationView.name)
        hasBegun = true
        view.setVisibleMapRect(MKMapRect(input.area.padded()), animated: false)
        start(view)
        look(view)
    }

    /// MapKit doesn't zoom out to the whole world. When the photos are too far
    /// apart for it, the map would start between them, on an ocean maybe. It
    /// goes to where most of them are instead.
    private func start(_ view: MKMapView) {
        guard !hasStarted else { return }
        let shown = MapArea(view.region)
        guard !shown.fits(input.area) else { return }
        hasStarted = true
        if let most = MapArea(aroundMost: input.places(), height: shown.height * 0.75, width: shown.width * 0.75) {
            view.setVisibleMapRect(MKMapRect(most.padded()), animated: false)
        }
    }

    func mapViewDidChangeVisibleRegion(_ view: MKMapView) {
        guard hasBegun else { return }
        start(view)
        look(view)
    }

    func mapView(_ view: MKMapView, regionDidChangeAnimated animated: Bool) {
        guard hasBegun else { return }
        start(view)
        hasStarted = true
        look(view)
    }

    // MARK: Pins

    private func look(_ view: MKMapView) {
        guard view.bounds.width > 0 else { return }
        let area = MapArea(view.region)
        let level = area.level(points: view.bounds.width, distance: PinPicture.distance)
        if let wanted, wanted.level == level, wanted.area.contains(area) { return }
        wanted = Wanted(level: level, area: area.widened())
        findPins(view)
    }

    private func findPins(_ view: MKMapView) {
        guard let wanted else { return }
        search?.cancel()
        search = Task { [weak self, weak view, map = input.map] in
            let spots = await map.spots(level: wanted.level, in: wanted.area)
            if let self, let view, !Task.isCancelled { show(spots, view) }
        }
    }

    private func show(_ spots: [PhotoSpot], _ view: MKMapView) {
        var old = pins
        pins = [:]
        var added: [PinAnnotation] = []
        for pin in spots.compactMap({ MapPin($0, input.photos) }) {
            if let annotation = old.removeValue(forKey: pin.id) {
                pins[pin.id] = annotation
                guard annotation.pin != pin else { continue }
                annotation.pin = pin
                annotation.coordinate = CLLocationCoordinate2D(pin.spot.place)
                draw(annotation, view)
            } else {
                let annotation = PinAnnotation(pin)
                pins[pin.id] = annotation
                added.append(annotation)
            }
        }
        view.removeAnnotations(Array(old.values))
        view.addAnnotations(added)
    }

    /// Nothing for a pin outside of what shows, which has no view.
    private func draw(_ annotation: PinAnnotation, _ view: MKMapView) {
        (view.view(for: annotation) as? PinAnnotationView)?.show(annotation.pin, input.pictures, scale: input.scale)
    }

    func mapView(_ view: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard let annotation = annotation as? PinAnnotation else { return nil }
        let pin = view.dequeueReusableAnnotationView(withIdentifier: PinAnnotationView.name, for: annotation)
        (pin as? PinAnnotationView)?.show(annotation.pin, input.pictures, scale: input.scale)
        return pin
    }

    func mapView(_ view: MKMapView, didSelect pin: MKAnnotationView) {
        guard let annotation = pin.annotation as? PinAnnotation else { return }
        // Or another click on it would do nothing after the way back.
        view.deselectAnnotation(annotation, animated: false)
        input.open(annotation.pin.spot)
    }
}

private final class PinAnnotation: NSObject, MKAnnotation {
    var pin: MapPin
    /// MapKit follows it.
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(_ pin: MapPin) {
        self.pin = pin
        coordinate = CLLocationCoordinate2D(pin.spot.place)
    }
}

private final class PinAnnotationView: MKAnnotationView {
    static let name = "pin"

    private var loading: Task<Void, Never>?

    func show(_ pin: MapPin, _ pictures: PictureCache, scale: CGFloat) {
        // The spots are far enough apart that all can show.
        displayPriority = .required
        collisionMode = .none
        canShowCallout = false
        let text = "\(Words.photos(pin.spot.photos.count)), \(Words.place(pin.spot.place))"
        #if os(macOS)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(text)
        #else
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = text
        #endif
        loading?.cancel()
        loading = Task { [weak self, isEmpty = image == nil] in
            await PinPicture.load(pin, from: pictures, scale: scale, isEmpty: isEmpty) { picture in
                #if os(macOS)
                    let size = NSSize(width: PinPicture.side, height: PinPicture.side)
                    self?.image = NSImage(cgImage: picture.image, size: size)
                #else
                    self?.image = UIImage(cgImage: picture.image, scale: scale, orientation: .up)
                #endif
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel()
        image = nil
    }
}

extension CLLocationCoordinate2D {
    init(_ place: Place) { self.init(latitude: place.latitude, longitude: place.longitude) }
}

extension MKMapRect {
    init(_ area: MapArea) {
        let half = area.height / 2, latitude = area.center.latitude, longitude = area.center.longitude
        // The map ends at 85 degrees.
        let north = MKMapPoint(CLLocationCoordinate2D(latitude: min(85, latitude + half), longitude: longitude))
        let south = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, latitude - half), longitude: longitude))
        let width = area.width / 360 * MKMapSize.world.width
        self.init(x: north.x - width / 2, y: north.y, width: width, height: south.y - north.y)
    }
}

extension MapArea {
    init(_ region: MKCoordinateRegion) {
        self.init(
            center: Place(latitude: region.center.latitude, longitude: region.center.longitude),
            height: region.span.latitudeDelta, width: region.span.longitudeDelta)
    }
}
