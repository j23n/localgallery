import GalleryModel
import GalleryPlaces
import MapKit
import SwiftUI

/// Photos that get a place, while the person picks it.
struct PlaceQuestion: Identifiable {
    let id = UUID()
    var photos: [EntityID]
    /// The one they have, or a suggestion.
    var place: Place?
}

/// Picks where photos were taken: a town by its name, a place where there are
/// other photos, or a point on the map.
struct PlacePicker: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let question: PlaceQuestion
    /// Runs when the photos got a place.
    var onDone: () -> Void = {}
    @State private var place: Place?
    @State private var text = ""
    @State private var search: TownSearch?
    @State private var towns: [FoundTown] = []
    /// Apple sends the map, and so learns the area. That's why it takes a tap.
    @State private var showsMap = false

    init(question: PlaceQuestion, onDone: @escaping () -> Void = {}) {
        self.question = question
        self.onDone = onDone
        _place = State(initialValue: question.place)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsMap { PointMap(place: $place).frame(minHeight: 260) }
                List {
                    if !showsMap {
                        Button("Choose on a Map", systemImage: "map") { showsMap = true }
                            .foregroundStyle(Design.accentText)
                            .help("Apple sends the map and learns which area you look at.")
                    }
                    if !text.isEmpty {
                        ForEach(towns) { town in
                            row(town.town.town, town.town.country ?? "", town.place)
                        }
                    } else if !known.isEmpty {
                        Section("Your Places") { ForEach(known, id: \.place) { row($0.name, $0.detail, $0.place) } }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(Design.background)
            .searchable(text: $text, placement: Self.placement, prompt: "Search for a Town")
            .navigationTitle("Place for \(Words.photos(question.photos.count))")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add Place") {
                        library.send(.setPlace(question.photos, place))
                        onDone()
                        dismiss()
                    }
                    .disabled(place == nil)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let place {
                    Label(Words.place(place), systemImage: "mappin.and.ellipse")
                        .font(.headline)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(Design.soft)
                }
            }
        }
        .foregroundStyle(Design.ink)
        .frame(minWidth: 340, idealWidth: 520, minHeight: 440, idealHeight: 600)
        .task(id: text) { await find() }
    }

    private func row(_ name: String, _ detail: String, _ town: Place) -> some View {
        Button {
            place = town
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.semibold)
                    Text(detail).font(.callout).foregroundStyle(Design.ink2)
                }
                Spacer()
                if place == town { Image(systemName: "checkmark").foregroundStyle(Design.accentText) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(place == town ? .isSelected : [])
    }

    /// The towns with the most photos.
    private var known: [(name: String, detail: String, place: Place)] {
        library.places.found.towns.prefix(30).compactMap { town in
            guard let place = library.index.photos[town.cover]?.place else { return nil }
            let country = PlaceNames.shared.town(at: place)?.country
            return (
                town.name, [country, Words.photos(town.photos.count)].compactMap(\.self).joined(separator: ", "), place
            )
        }
    }

    private func find() async {
        guard !text.isEmpty else {
            towns = []
            return
        }
        // Each letter starts it again.
        guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
        let known = search
        let typed = text
        let found = await Task.detached(priority: .userInitiated) {
            let all = known ?? PlaceNames.shared.search()
            return (search: all, towns: all?.towns(startingWith: typed) ?? [])
        }.value
        search = found.search
        if !Task.isCancelled { towns = found.towns }
    }

    private static var placement: SearchFieldPlacement {
        #if os(iOS)
            .navigationBarDrawer(displayMode: .always)
        #else
            .automatic
        #endif
    }
}

/// Apple's map with one pin. A tap moves it.
private struct PointMap: View {
    @Binding var place: Place?
    @State private var camera: MapCameraPosition
    @State private var tapped: Place?

    init(place: Binding<Place?>) {
        _place = place
        _camera = State(initialValue: Self.camera(place.wrappedValue))
    }

    var body: some View {
        MapReader { map in
            Map(position: $camera) {
                if let place { Marker("", coordinate: Self.point(place)).tint(Design.accent) }
            }
            .onTapGesture { spot in
                guard let point = map.convert(spot, from: .local) else { return }
                let new = Place(latitude: point.latitude, longitude: point.longitude)
                (tapped, place) = (new, new)
            }
        }
        // To a town from the list, but not away from under a tap.
        .onChange(of: place) { if place != tapped { withAnimation { camera = Self.camera(place) } } }
        .accessibilityLabel("Map")
    }

    private static func point(_ place: Place) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
    }

    private static func camera(_ place: Place?) -> MapCameraPosition {
        guard let place else { return .automatic }
        return .region(MKCoordinateRegion(center: point(place), latitudinalMeters: 20_000, longitudinalMeters: 20_000))
    }
}
