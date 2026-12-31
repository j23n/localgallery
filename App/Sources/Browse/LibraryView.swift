import GalleryMemories
import GalleryModel
import GalleryPlaces
import SwiftUI

/// Where a link inside the library leads.
enum Route: Hashable {
    case photo(EntityID, PhotoSource)
    case album(EntityID)
    case albums
    case person(EntityID)
    case people
    case memory(Memory.ID)
    case memories
    case similar
    case similarGroup(SimilarGroup.ID)
    /// Photos without a place.
    case missingPlaces
    case missingGroup(EntityID)
    case places
    /// The map with all photos, around a town or a country at first.
    case photoMap(PhotoPlace.ID?)
    case grid(PhotoSource)
    case reviews
    case review(String)
    case settings
    case sync

    /// Whether the toolbar has the search field there. Next to a photo's or a
    /// map's own buttons, it would be in the way.
    var hasSearch: Bool {
        switch self {
        case .photo, .photoMap, .similarGroup, .missingGroup, .review, .settings, .sync: false
        default: true
        }
    }

    /// Whether it's a photo by itself, with nothing floating over it.
    var isPhoto: Bool { if case .photo = self { true } else { false } }
}

/// The library's sections: a tab bar on iPhone, a sidebar with all albums on
/// iPad and Mac, where a field in the toolbar searches. An iPhone opens on Photos,
/// the others on Collections. An iPhone keeps its tab bar when it's turned and
/// gets wide.
struct LibraryView: View {
    enum Section: Hashable {
        case photos, collections, search
        case people, places, favorites, similar, missingPlaces, reviews, trash
        case album(EntityID)
    }

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @State private var choice = SectionChoice(Launch.section ?? (LibraryView.hasSidebar ? .collections : .photos))
    @State private var column = NavigationSplitViewColumn.detail
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var room = BottomRoom()
    #if os(macOS)
        /// Whether the sidebar is away because an older version quit with its map
        /// open. The window remembers that, so it has to come back once.
        @AppStorage("mapHidesSidebar") private var mapHidSidebar = false
    #endif

    var body: some View {
        #if os(iOS)
            @Bindable var library = library
        #endif
        Group {
            if Self.hasSidebar { split } else { tabs }
        }
        .onChange(of: app.linkToShow, initial: true) {
            if let link = app.linkToShow { choice.chosen = link.section }
        }
        // Here, because Collections may not have been open yet.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            library.memories.pickToday()
        }
        .environment(room)
        .environment(choice)
        .alert(
            "That didn’t work",
            isPresented: Binding {
                library.failure != nil
            } set: {
                if !$0 { library.failure = nil }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(library.failure ?? "")
        }
        #if os(iOS)
            .fullScreenCover(item: $library.playing) { SlideshowView(id: $0.id) }
        #endif
        .modifier(ExportAlert())
        .modifier(NewAlbumAlert())
        .modifier(RenameAlert())
        .modifier(QuestionAlert())
        .modifier(FacesQuestion())
        .modifier(WhoIsMeant())
        .modifier(SettingsSheet())
        .modifier(UnsavedEditQuestion(choice: choice))
    }

    /// Whether the albums and folders are in a sidebar.
    static var hasSidebar: Bool {
        #if os(macOS)
            true
        #else
            UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $column) {
            Sidebar(section: Bindable(choice).chosen)
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 400)
        } detail: {
            let section = choice.section ?? .collections
            screens(of: section).id(section)
        }
        #if os(macOS)
            .onAppear {
                guard mapHidSidebar else { return }
                columns = .all
                mapHidSidebar = false
            }
        #endif
        #if os(iOS)
            // An upright iPad has no room for the sidebar next to a screen.
            .onGeometryChange(for: Bool.self) {
                $0.size.width > $0.size.height
            } action: { isWide in
                columns = isWide ? .all : .detailOnly
            }
        #endif
    }

    private var tabs: some View {
        TabView(
            selection: Binding { choice.chosen ?? .photos } set: { choice.chosen = $0 }
        ) {
            Tab("Photos", systemImage: "photo.on.rectangle", value: Section.photos) { screens(of: .photos) }
            Tab("Collections", systemImage: "rectangle.stack", value: Section.collections) {
                screens(of: .collections)
            }
            Tab("Search", systemImage: "magnifyingglass", value: Section.search, role: .search) {
                screens(of: .search)
            }
        }
        .modifier(FloatingBars(bottom: 56))
    }

    @ViewBuilder private func screens(of section: Section) -> some View {
        switch section {
        case .photos: Screens(following: .photos) { PhotosView() }
        case .collections: Screens(following: .collections, hasSharedParts: true) { CollectionsView() }
        case .search: Screens { SearchTab() }
        case .people: Screens { PeopleView() }
        case .places: Screens { PlacesView() }
        case .favorites: Screens { SourceView(source: .favorites) }
        case .similar: Screens { SimilarView() }
        case .missingPlaces: Screens { MissingPlacesView() }
        case .reviews: Screens { ReviewsView() }
        case .trash: Screens { SourceView(source: .trashed) }
        case .album(let id): Screens { AlbumView(id: id) }
        }
    }
}

/// The screens that are open in a section, over its first one.
@MainActor @Observable
final class ScreenPath {
    var routes = Launch.route.map { [$0] } ?? []

    /// Goes to a screen from where a link can't, such as a toolbar or a map.
    func open(_ route: Route) { routes.append(route) }
}

/// The floating bars where there's a sidebar: in the middle of a screen, not of
/// the window. They're on each screen, because next to a sidebar, one that's
/// opened covers what's on the stack. On an iPhone they're over the tabs.
private struct SidebarBars: ViewModifier {
    var isShown = true

    func body(content: Content) -> some View {
        if LibraryView.hasSidebar, isShown { content.modifier(FloatingBars()) } else { content }
    }
}

/// A section's own stack of screens.
struct Screens<Content: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    /// The section that this is, if a widget can link to it.
    var following: LibraryView.Section?
    /// Whether SyncKit's screens are on the first one. They bring their own
    /// text colors.
    var hasSharedParts = false
    @ViewBuilder var content: Content
    @State private var path = ScreenPath()

    var body: some View {
        NavigationStack(path: $path.routes) {
            Group {
                if hasSharedParts { content } else { content.foregroundStyle(Design.ink) }
            }
            .searchesLibrary()
            .coversTitleBar()
            .modifier(SidebarBars())
            .environment(path)
            .navigationDestination(for: Route.self) { route in
                Group {
                    switch route {
                    case .settings: SettingsView()
                    case .sync: SyncPage()
                    default: screen(for: route).foregroundStyle(Design.ink).searchesLibrary(route.hasSearch)
                    }
                }
                .coversTitleBar()
                // On each screen: next to a sidebar, they don't get it from the stack.
                .modifier(SidebarBars(isShown: !route.isPhoto))
                .environment(path)
            }
        }
        .onChange(of: library.isLoaded ? app.linkToShow : nil, initial: true) { _, link in
            guard let link, link.section == following else { return }
            let routes = library.screens(for: link)
            if case .inPeople(let id) = link {
                let people = library.inPeople.book.linked(to: id, in: library.state.people)
                library.whoIsMeant = people.count > 1 ? people : []
            }
            app.link = nil
            // On an iPad, a section stays white if it opens its screens while it takes
            // the place of one that has some open too.
            if LibraryView.hasSidebar { Task { path.routes = routes } } else { path.routes = routes }
        }
    }

    @ViewBuilder private func screen(for route: Route) -> some View {
        switch route {
        case .photo(let id, let source): PhotoView(first: id, source: source).id(id)
        case .album(let id): AlbumView(id: id)
        case .albums: AlbumsView()
        case .person(let id): SourceView(source: .person(id))
        case .people: PeopleView()
        case .memory(let id): MemoryView(id: id)
        case .memories: MemoriesView()
        case .similar: SimilarView()
        case .similarGroup(let id): SimilarChooser(group: id)
        case .missingPlaces: MissingPlacesView()
        case .missingGroup(let id): MissingGroupView(id: id)
        case .places: PlacesView()
        case .photoMap(let place): PhotoMapView(place: place)
        case .grid(let source): SourceView(source: source)
        case .reviews: ReviewsView()
        case .review(let id): ReviewView(id: id)
        case .settings, .sync: EmptyView()
        }
    }
}

/// Menus close before an alert of their own could open, so these sit here.
private struct NewAlbumAlert: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(
            library.making?.kind == .folder ? "New Folder" : "New Album",
            isPresented: Binding {
                library.making != nil
            } set: {
                if !$0 { library.making = nil }
            },
            presenting: library.making
        ) { new in
            NameField(name: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Make") {
                library.send(.makeAlbum(id: Album.newID(), name: title, kind: new.kind, parent: new.parent))
                name = ""
            }
            .disabled(title.isEmpty)
        }
    }

    private var title: String { name.trimmingCharacters(in: .whitespaces) }
}

private struct RenameAlert: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(
                "Rename",
                isPresented: Binding {
                    library.renaming != nil
                } set: {
                    if !$0 { library.renaming = nil }
                },
                presenting: library.renaming
            ) { renaming in
                NameField(name: $name)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    let name = name.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.send(renaming.change(to: name)) }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .onChange(of: library.renaming?.name) { _, new in name = new ?? name }
    }
}

private struct FacesQuestion: ViewModifier {
    @Environment(LibraryModel.self) private var library

    func body(content: Content) -> some View {
        @Bindable var library = library
        content
            .sheet(item: $library.asking) { FacesSheet(question: $0) }
            .sheet(item: $library.wrongPhotos) { WrongPhotosSheet(wrong: $0) }
            .sheet(item: $library.choosingPicture) { PersonPictureSheet(person: $0) }
            .sheet(item: $library.linking) { LinkContactSheet(person: $0) }
            .sheet(item: $library.showingContact) { ContactSheet(contact: $0) }
            .sheet(item: $library.linkingInPeople) { LinkInPeopleSheet(person: $0) }
            .onChange(of: library.isLoaded, initial: true) {
                if Launch.asksWho, let group = library.state.faceGroups.first {
                    library.asking = FaceQuestion(kind: .who(likely: group.likely), faces: group.faces)
                }
                guard library.isLoaded, case .person(let id) = Launch.route else { return }
                let person = library.index.people[id]
                if Launch.linksContact { library.linking = person }
                if Launch.linksInPeople { library.linkingInPeople = person }
                if Launch.showsContact {
                    library.showingContact = person?.contact.map { Contact(id: $0.id, name: $0.name) }
                }
            }
    }
}

private struct QuestionAlert: ViewModifier {
    @Environment(LibraryModel.self) private var library

    func body(content: Content) -> some View {
        content.alert(
            library.question?.title ?? "",
            isPresented: Binding {
                library.question != nil
            } set: {
                if !$0 { library.question = nil }
            },
            presenting: library.question
        ) { question in
            Button("Cancel", role: .cancel) {}
            Button(question.action, role: .destructive) { library.send(question.change) }
        } message: { question in
            Text(question.message)
        }
    }
}
