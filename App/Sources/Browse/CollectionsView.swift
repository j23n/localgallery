import GalleryModel
import SwiftUI
import SyncKitUI

/// The start page: what needs an answer, memories, people, places, albums, similar
/// photos, and the rest.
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
                    row("Memories", link: .memories) {
                        ForEach(library.memories.today) { memory in
                            NavigationLink(value: Route.memory(memory.id)) { MemoryCard(memory: memory) }
                                .frame(width: 264)
                        }
                    }
                } else if library.memories.isLoaded, !recent.isEmpty {
                    // A new library has no memories yet.
                    row("Recent Months", link: nil) {
                        ForEach(recent) { month in
                            NavigationLink(value: Route.grid(.month(month.id))) { MonthCard(month: month) }
                        }
                    }
                }
                if library.asksAboutFaces { FindPeopleCard().padding(.horizontal, 16) }
                if let newPhotos = app.newPhotos { NewPhotosCards(model: newPhotos) }
                if !library.visiblePeople.isEmpty || !library.state.faceGroups.isEmpty {
                    row("People", link: .people) {
                        ForEach(library.state.faceGroups.prefix(3)) { group in
                            FaceGroupCard(group: group).frame(width: 124)
                        }
                        ForEach(library.visiblePeople.prefix(12)) { person in
                            NavigationLink(value: Route.person(person.id)) { PersonCard(person: person) }
                                .frame(width: 124)
                        }
                    }
                }
                if library.places.count > 0 {
                    row("Places", link: .places) {
                        NavigationLink(value: Route.photoMap(nil)) { MapCard() }.frame(width: 124)
                        ForEach(library.places.found.towns.prefix(12)) { town in
                            NavigationLink(value: Route.grid(.place(town.id))) { PlaceCard(place: town) }
                                .frame(width: 124)
                        }
                    }
                }
                if !library.state.photos.isEmpty || !library.state.albums.isEmpty {
                    // The sidebar has all albums, where there's one.
                    row("Albums", link: LibraryView.hasSidebar ? nil : .albums) {
                        if albums.isEmpty {
                            Button("New Album…", systemImage: "plus") { library.making = .init() }
                                .buttonStyle(SecondButtonStyle())
                        }
                        ForEach(albums) { album in
                            NavigationLink(value: Route.album(album.id)) { AlbumCard(album: album) }
                                .frame(width: 168)
                        }
                    }
                }
                if !library.state.similar.isEmpty {
                    row("Similar Photos", link: .similar) {
                        ForEach(library.state.similar.prefix(12)) { group in
                            NavigationLink(value: Route.similarGroup(group.id)) { SimilarCard(group: group) }
                                .frame(width: 140)
                        }
                    }
                }
                if !library.state.photos.isEmpty { more }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Design.ink)
            .padding(.vertical, 12)
        }
        .background(Design.background)
        .navigationTitle("Collections")
        .settingsButton()
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            library.memories.pickToday()
        }
    }

    private var recent: [PhotoMonth] { Array(library.index.months.filter { !$0.photos.isEmpty }.prefix(8)) }

    private var albums: [Album] {
        library.state.albums.filter { $0.kind == .album }.sorted { newest($0) > newest($1) }
    }

    private func newest(_ album: Album) -> Date {
        album.photos.compactMap { library.index.photos[$0]?.sortDate }.max() ?? .distantPast
    }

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

    private func row(_ title: String, link: Route?, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if let link {
                    NavigationLink("See All", value: link).font(.subheadline.weight(.medium))
                        .foregroundStyle(Design.accentText)
                }
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) { content() }
                    .padding(.horizontal, 16)
            }
            .scrollIndicators(.never)
        }
    }

    private var more: some View {
        VStack(spacing: 0) {
            link("Favorites", "heart", .grid(.favorites))
            Divider().padding(.leading, 52)
            link("Hidden", "eye.slash", .grid(.hidden))
            Divider().padding(.leading, 52)
            link("Recently Deleted", "trash", .grid(.trashed))
        }
        .card()
        .padding(.horizontal, 16)
    }

    private func link(_ title: String, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: symbol).foregroundStyle(Design.accentText).frame(width: 24)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Design.ink3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
    }
}

/// The shared cards about sync: how much of the library has arrived, and the
/// offer to turn it on. They take no room when there's nothing to say.
private struct SyncCards: View {
    let model: SyncModel

    var body: some View {
        VStack(spacing: 0) {
            SyncProgressView(model: model).padding(.top, 12)
            SyncOfferView(model: model).padding(.top, model.offersSync ? 12 : 0)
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
