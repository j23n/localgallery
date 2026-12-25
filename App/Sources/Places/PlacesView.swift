import GalleryModel
import GalleryPlaces
import SwiftUI

/// The way to the map, and all towns by country.
struct PlacesView: View {
    @Environment(LibraryModel.self) private var library
    /// The countries that show all their towns.
    @State private var open: Set<PhotoCountry.ID> = []

    /// How many towns a country shows at first.
    private static let few = 12

    var body: some View {
        let places = library.places
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if places.count > 0 { map }
                ForEach(places.found.countries) { country in section(country) }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Design.background)
        .overlay {
            if places.isLoaded, places.count == 0 { NoPlaces() }
        }
        .navigationTitle("Places")
    }

    private var map: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: Route.photoMap(nil)) {
                HStack(spacing: 14) {
                    Image(systemName: "map").font(.title2).foregroundStyle(Design.accentText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Map").font(.headline)
                        Text(Words.photos(library.places.count)).font(.subheadline).foregroundStyle(Design.ink2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
                }
                .padding(14)
                .background(Design.soft, in: .rect(cornerRadius: Design.cardRadius))
                .contentShape(.rect)
            }
            Text("Apple sends the map and learns which area you look at. It doesn’t get your photos.")
                .font(.footnote)
                .foregroundStyle(Design.ink2)
        }
    }

    private func section(_ country: PhotoCountry) -> some View {
        let isShort = country.towns.count > Self.few && !open.contains(country.id)
        return VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: Route.grid(.place(country.id))) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(country.place.name).font(.title3.bold())
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
                    Spacer()
                    Text(Words.photos(country.place.photos.count)).font(.caption).foregroundStyle(Design.ink2)
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                ForEach(isShort ? Array(country.towns.prefix(Self.few)) : country.towns) { town in
                    NavigationLink(value: Route.grid(.place(town.id))) { PlaceCard(place: town) }
                }
            }
            if isShort {
                Button("Show All \(country.towns.count.formatted()) Places") { open.insert(country.id) }
                    .buttonStyle(SecondButtonStyle())
            }
        }
    }
}

/// A place's cover with its name.
struct PlaceCard: View {
    @Environment(LibraryModel.self) private var library
    let place: PhotoPlace

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let cover = library.index.photos[place.cover] {
                    PictureView(key: PictureKey(cover, size: .thumb))
                } else {
                    Design.grouped
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(Words.photos(place.photos.count)).font(.caption)
                }
                .foregroundStyle(.white)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
    }
}

/// The way to the map, among the places in Collections. It has no map on it,
/// because Apple would learn the area without being asked.
struct MapCard: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Design.soft
            .aspectRatio(1, contentMode: .fit)
            .overlay { Image(systemName: "map").font(.largeTitle).foregroundStyle(Design.accentText).offset(y: -14) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Map").font(.subheadline.weight(.semibold))
                    Text(Words.photos(library.places.count)).font(.caption).foregroundStyle(Design.ink2)
                }
                .padding(10)
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
    }
}

struct NoPlaces: View {
    var body: some View {
        ContentUnavailableView(
            "No places yet", systemImage: "map",
            description: Text("Photos show up here when they know where they were taken."))
    }
}
