import GalleryModel
import SwiftUI
import SyncKitUI

/// The start page on iPad and Mac: what needs an answer, memories, people,
/// places, albums, similar photos, and the rest.
struct CollectionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ScrollView {
            if let syncing = app.syncing { SyncCards(model: syncing) }
            VStack(alignment: .leading, spacing: 28) {
                if !library.state.reviews.isEmpty { reviews }
                if library.isLoaded, library.state.photos.isEmpty, app.canAdd { EmptyLibrary().padding(.top, 40) }
                if !library.memories.today.isEmpty {
                    memories
                } else if library.memories.isLoaded, !recent.isEmpty {
                    // A new library has no memories yet.
                    months
                }
                if library.asksAboutFaces { FindPeopleCard().padding(.horizontal, 16) }
                if let newPhotos = app.newPhotos { NewPhotosCards(model: newPhotos) }
                if !library.visiblePeople.isEmpty || !library.state.faceGroups.isEmpty { people }
                if library.places.count > 0 { places }
                if !library.index.albumsByNewest.isEmpty {
                    albums
                } else if !library.state.photos.isEmpty || !library.state.albums.isEmpty {
                    noAlbums
                }
                if !library.state.similar.isEmpty { similar }
                if !library.state.photos.isEmpty {
                    favorites
                    utilities
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Design.ink)
            .padding(.vertical, 12)
        }
        .background(Design.background)
        .navigationTitle("Collections")
        .settingsButton()
    }

    private var recent: [PhotoMonth] { Array(library.index.months.filter { !$0.photos.isEmpty }.prefix(8)) }

    private var reviews: some View {
        NavigationLink(value: Route.reviews) {
            HStack(spacing: 12) {
                Image(systemName: "square.on.square").foregroundStyle(Design.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Words.things(library.state.reviews.count)).font(.headline)
                    Text("Your devices made different changes").font(.subheadline).foregroundStyle(Design.ink2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
            }
            .padding(14)
            .background(Design.soft, in: .rect(cornerRadius: Design.cardRadius))
            .contentShape(.rect)
        }
        .padding(.horizontal, 16)
    }

    private var memories: some View {
        let today = library.memories.today
        return TileRow(
            title: "Memories", link: .memories, size: .memory, hasAllReady: true, ready: today.count,
            total: library.memories.all.count
        ) { count in
            ForEach(today.prefix(count)) { memory in
                NavigationLink(value: Route.memory(memory.id)) { MemoryCard(memory: memory) }
            }
        }
    }

    private var months: some View {
        VStack(alignment: .leading, spacing: 10) {
            TileRowTitle(title: "Recent Months")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: TileSize.gap) {
                    ForEach(recent) { month in
                        NavigationLink(value: Route.grid(.month(month.id))) { MonthCard(month: month) }
                    }
                }
                .padding(.horizontal, TileSize.margin)
            }
            .scrollIndicators(.never)
        }
    }

    private var people: some View {
        let people = library.visiblePeople
        // The page behind it also asks about faces without a name. They count here,
        // so that the way there shows even before anyone has a name.
        return TileRow(
            title: "People", link: .people, rows: 2, ready: people.count,
            total: library.state.faceGroups.count + people.count
        ) { count in
            ForEach(people.prefix(count)) { person in
                NavigationLink(value: Route.person(person.id)) { PersonCard(person: person) }
            }
        }
    }

    private var places: some View {
        let towns = library.places.found.towns
        // The map is a tile too.
        return TileRow(title: "Places", link: .places, ready: towns.count + 1, total: towns.count + 1) { count in
            if count > 0 { NavigationLink(value: Route.photoMap(nil)) { MapCard() } }
            ForEach(towns.prefix(max(0, count - 1))) { town in
                NavigationLink(value: Route.grid(.place(town.id))) { PlaceCard(place: town) }
            }
        }
    }

    private var albums: some View {
        let albums = library.index.albumsByNewest
        return TileRow(
            title: "Albums", link: .albums, size: .album, rows: 2, ready: albums.count, total: albums.count
        ) { count in
            ForEach(albums.prefix(count)) { album in
                NavigationLink(value: Route.album(album.id)) { AlbumCard(album: album) }
            }
        }
    }

    private var noAlbums: some View {
        VStack(alignment: .leading, spacing: 10) {
            // There can be folders without an album in them.
            TileRowTitle(title: "Albums", link: library.state.albums.isEmpty ? nil : .albums)
            Button("New Album…", systemImage: "plus") { library.making = .init() }
                .buttonStyle(SecondButtonStyle())
                .padding(.horizontal, TileSize.margin)
        }
    }

    private var similar: some View {
        let groups = library.state.similar
        return TileRow(
            title: "Similar Photos", link: .similar, size: .similar, ready: groups.count, total: groups.count
        ) { count in
            ForEach(groups.prefix(count)) { group in
                NavigationLink(value: Route.similarGroup(group.id)) { SimilarCard(group: group) }
            }
        }
    }

    private var favorites: some View {
        link("Favorites", "heart", .grid(.favorites))
            .card()
            .padding(.horizontal, 16)
    }

    private var utilities: some View {
        VStack(alignment: .leading, spacing: 10) {
            TileRowTitle(title: "Utilities")
            links
        }
    }

    private var links: some View {
        VStack(spacing: 0) {
            link("Similar Photos", "square.stack.3d.down.right", .similar, count: library.state.similar.count)
            Divider().padding(.leading, 52)
            link("Missing Places", "mappin.slash", .missingPlaces, count: library.missing.found.suggested.count)
            Divider().padding(.leading, 52)
            link("Hidden", "eye.slash", .grid(.hidden))
            Divider().padding(.leading, 52)
            link("Recently Deleted", "trash", .grid(.trashed))
        }
        .card()
        .padding(.horizontal, 16)
    }

    private func link(_ title: String, _ symbol: String, _ route: Route, count: Int = 0) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(Design.accentText).frame(width: 24)
                Text(title)
                Spacer()
                if count > 0 { Text(count.formatted()).foregroundStyle(Design.ink2) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
    }
}

/// The shared cards about sync: how much of the library has arrived, the offer
/// to turn it on, and that the storage is full. They take no room when there's
/// nothing to say.
private struct SyncCards: View {
    let model: SyncModel

    var body: some View {
        VStack(spacing: 0) {
            SyncProgressView(model: model).padding(.top, 12)
            SyncOfferView(model: model).padding(.top, 12)
        }
        .padding(.horizontal, 16)
    }
}

private struct MonthCard: View {
    let month: PhotoMonth

    var body: some View {
        Color.clear
            .frame(width: 220, height: 260)
            .overlay { PictureView(key: PictureKey(month.photos[0], size: .preview), placeholder: .thumb) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Words.month(month)).font(.system(.title2, design: .serif)).italic()
                    Text(Words.photos(month.photos.count)).font(.caption)
                }
                .foregroundStyle(.white)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
            .accessibilityElement(children: .combine)
    }
}
