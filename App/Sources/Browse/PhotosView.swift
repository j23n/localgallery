import GalleryModel
import SwiftUI

/// All photos, by month when they're sorted by the date they were taken.
struct PhotosView: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @State private var selection: Set<EntityID>?

    var body: some View {
        PhotoGrid(blocks: blocks, source: .all, selection: $selection) {}
        .overlay {
            if library.isLoaded, library.index.grid.isEmpty, app.canAdd { EmptyLibrary() }
        }
        .navigationTitle("Photos")
        // Never empty while it opens, or the title jumps once there are photos.
        .navigationSubtitle(
            library.isLoaded ? Words.months(library.index.months.filter { !$0.photos.isEmpty }) : " ")
        .toolbar {
            ToolbarItem {
                AddPhotosMenu()
            }
        }
        .selecting($selection, in: .all, isEmpty: library.index.grid.isEmpty)
        // A wide window has it in Collections, and Select needs the room.
        .settingsButton(isShown: width == .compact)
    }

    private var blocks: [GridBlock] {
        let order = library.order(of: .all), months = library.index.months
        guard order.key == .taken else {
            return [GridBlock(id: "all", title: nil, photos: library.photos(in: .all))]
        }
        return (order.isAscending ? months.reversed() : months).map { month in
            GridBlock(
                id: month.id, title: Words.month(month),
                photos: order.isAscending ? month.photos.reversed() : month.photos)
        }
    }
}

/// The photos of one source: an album, a person, favorites, or the bin.
struct SourceView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    let source: PhotoSource
    @State private var selection: Set<EntityID>?
    @State private var isErasing = false

    var body: some View {
        let photos = library.photos(in: source)
        PhotoGrid(blocks: [GridBlock(id: "all", title: nil, photos: photos)], source: source, selection: $selection) {
            if case .memory(let id) = source { MemoryHeader(id: id) }
            if source == .trashed, !photos.isEmpty {
                Text("Photos stay here for 30 days. Then they’re erased from all your devices.")
                    .font(.callout)
                    .foregroundStyle(Design.ink2)
                    .padding(16)
            }
            if case .person(let id) = source { GuessedFaces(person: id) }
        }
        .overlay {
            if photos.isEmpty { ContentUnavailableView(empty.title, systemImage: empty.symbol) }
        }
        .navigationTitle(title)
        .toolbar {
            if case .person(let id) = source, let person = library.index.people[id] {
                ToolbarItem { PersonMenu(person: person) { selection = [] } }
            }
            if case .place(let id) = source, !photos.isEmpty {
                ToolbarItem { Button("Show on Map", systemImage: "map") { path.open(.photoMap(id)) } }
            }
            if source == .trashed, !photos.isEmpty {
                ToolbarItem {
                    Button("Erase All", role: .destructive) { isErasing = true }
                        // On the button, or the iPad asks far away from it.
                        .confirmationDialog(
                            "Erase \(Words.photos(photos.count)) from all your devices?", isPresented: $isErasing,
                            titleVisibility: .visible
                        ) {
                            Button("Erase", role: .destructive) { library.send(.erase(photos.map(\.id))) }
                        } message: {
                            Text("This can’t be undone.")
                        }
                }
            }
        }
        .selecting($selection, in: source, isEmpty: photos.isEmpty)
        .onChange(of: photos.isEmpty, initial: true) {
            if Launch.selects, !photos.isEmpty { selection = Set(photos.prefix(3).map(\.id)) }
        }
    }

    private var title: String {
        switch source {
        case .all: "Photos"
        case .month(let id): library.index.months.first { $0.id == id }.map(Words.month) ?? "Photos"
        case .favorites: "Favorites"
        case .hidden: "Hidden"
        case .trashed: "Recently Deleted"
        case .album(let id): library.index.albums[id]?.name ?? "Album"
        case .person(let id): library.index.people[id]?.name ?? "Person"
        case .tag(let tag): tag
        case .memory(let id): library.memories[id]?.title ?? "Memory"
        case .place(let id): library.places.found[id]?.name ?? "Place"
        case .spot(let spot): Words.place(spot.place)
        case .search: "Search"
        }
    }

    private var empty: (title: String, symbol: String) {
        switch source {
        case .favorites: ("No favorites yet", "heart")
        case .hidden: ("No hidden photos", "eye.slash")
        case .trashed: ("Nothing was deleted", "trash")
        default: ("No photos", "photo")
        }
    }
}

/// What an empty library offers.
struct EmptyLibrary: View {
    var body: some View {
        ContentUnavailableView {
            Label("No photos yet", systemImage: "photo.on.rectangle")
        } description: {
            Text("Import copies photos and videos into LocalGallery. Your files stay where they are.")
        } actions: {
            AddPhotosMenu(title: "Import Photos…")
                .labelStyle(.titleOnly)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(MainButtonStyle())
                .fixedSize()
        }
    }
}
