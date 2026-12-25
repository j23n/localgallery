import GalleryModel
import GalleryPlaces
import SwiftUI

/// The small map over the places, which opens the large one. The app draws it
/// itself: Apple would learn the area from a map of theirs, and that only
/// happens once the person asks for it.
struct PlacesHeader: View {
    private struct Drawing {
        var frame: MapFrame
        var world: Bitmap?
        var spots: [PhotoSpot]
    }

    private struct Work: Equatable {
        var width: CGFloat
        var scale: CGFloat
        var version: Int
    }

    /// Keeps the pins whole, and off the title.
    private static let margins = MapFrame.Margins(top: 44, bottom: 116, sides: 44)

    @Environment(LibraryModel.self) private var library
    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 0
    @State private var drawing: Drawing?

    var body: some View {
        NavigationLink(value: Route.photoMap(nil)) {
            Design.sea
                .frame(height: Hero.height)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    width = $0
                }
                .overlay {
                    if let world = drawing?.world { Image(decorative: world.image, scale: scale) }
                }
                .overlay { Hero.shade }
                .overlay {
                    if let drawing { pins(drawing) }
                }
                .overlay(alignment: .bottom) { title }
                .modifier(Hero())
        }
        .help("Opens Apple’s map. Apple learns the area, but doesn’t get your photos.")
        .accessibilityLabel("Map, \(name), \(details)")
        .task(id: Work(width: width, scale: scale, version: library.places.version)) { await draw() }
    }

    private func draw() async {
        guard width > 0 else { return }
        // A window has many widths while its size changes. Only the last one counts.
        if drawing != nil { try? await Task.sleep(for: .milliseconds(80)) }
        guard !Task.isCancelled else { return }
        let overview = await library.places.map.overview(
            width: width, height: Hero.height, margins: Self.margins, distance: PinPicture.distance)
        guard let overview, !Task.isCancelled else { return }
        let world = await WorldPicture.drawn(overview.frame, scale: scale)
        guard !Task.isCancelled else { return }
        drawing = Drawing(frame: overview.frame, world: world, spots: overview.spots)
    }

    private func pins(_ drawing: Drawing) -> some View {
        ZStack {
            ForEach(drawing.spots.compactMap { MapPin($0, library.index.photos) }) { pin in
                PinView(pin: pin).position(drawing.frame.point(pin.spot.place))
            }
        }
        .frame(width: drawing.frame.width, height: drawing.frame.height)
    }

    private var title: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(Hero.title).italic()
                Text(details).font(.callout)
            }
            .foregroundStyle(.white)
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(Design.ink)
                .frame(width: 44, height: 44)
                .background(Design.accent, in: .circle)
        }
        .padding(20)
    }

    private var name: String {
        let count = library.places.found.towns.count
        // Photos at sea have no town.
        return count == 0 ? "Map" : Words.places(count)
    }

    /// Such as "4,214 photos in 9 countries".
    private var details: String {
        let photos = Words.photos(library.places.count)
        let countries = library.places.found.countries
        switch countries.count {
        case 0: return photos
        case 1: return "\(photos) in \(countries[0].place.name)"
        default: return "\(photos) in \(countries.count.formatted()) countries"
        }
    }
}

private struct PinView: View {
    private struct Work: Equatable {
        var pin: MapPin
        var scale: CGFloat
    }

    @Environment(LibraryModel.self) private var library
    @Environment(\.displayScale) private var scale
    let pin: MapPin
    @State private var picture: Bitmap?

    var body: some View {
        Color.clear
            .frame(width: PinPicture.side, height: PinPicture.side)
            .overlay {
                if let picture { Image(decorative: picture.image, scale: scale) }
            }
            .task(id: Work(pin: pin, scale: scale)) {
                await PinPicture.load(pin, from: library.pictures, scale: scale, isEmpty: picture == nil) {
                    picture = $0
                }
            }
    }
}
