import GalleryMemories
import GalleryModel
import SwiftUI
import SyncKitUI

/// Where a link inside the library leads.
enum Route: Hashable {
    case photo(EntityID, PhotoSource)
    case album(EntityID)
    case albums
    case person(EntityID)
    case people
    case memory(Memory.ID)
    case memories
    case grid(PhotoSource)
    case reviews
    case review(String)
    case settings
    case sync
}

/// The library's sections: a tab bar in a narrow window, a sidebar with all
/// albums in a wide one.
struct LibraryView: View {
    enum Section: Hashable {
        case albums, collections, photos, search
        case people, favorites, reviews, trash
        case album(EntityID)
    }

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.horizontalSizeClass) private var width
    @State private var section = Launch.section ?? .collections

    var body: some View {
        #if os(iOS)
            @Bindable var library = library
        #endif
        TabView(selection: $section) {
            if width == .compact {
                Tab("Albums", systemImage: "folder", value: Section.albums) {
                    Screens { AlbumsView(folder: nil) }
                }
            }
            // The same order in every width: an iPad's window that gets narrow
            // goes blank when its tabs change places.
            #if os(macOS)
                photosTab
                collectionsTab
            #else
                collectionsTab
                photosTab
            #endif
            Tab("Search", systemImage: "magnifyingglass", value: Section.search, role: .search) {
                Screens { SearchView() }
            }
            if width != .compact {
                sidebarTabs
                albumTabs
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSidebarBottomBar { SidebarSync() }
        .onChange(of: app.link, initial: true) { if app.link != nil { section = .collections } }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                ExportBanner()
                ImportBanner()
            }
            .padding(.bottom, 72)
        }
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
        .modifier(SettingsSheet())
    }

    private var collectionsTab: some TabContent<Section> {
        Tab("Collections", systemImage: "rectangle.stack", value: Section.collections) {
            Screens(followsLinks: true, hasSharedParts: true) { CollectionsView() }
        }
    }

    private var photosTab: some TabContent<Section> {
        Tab("Photos", systemImage: "photo.on.rectangle", value: Section.photos) {
            Screens { PhotosView() }
        }
    }

    // In parts, because Xcode 26's compiler crashes on one list of tabs inside
    // another.
    @TabContentBuilder<Section> private var sidebarTabs: some TabContent<Section> {
        Tab("People", systemImage: "person.crop.circle", value: Section.people) {
            Screens { PeopleView() }
        }
        Tab("Favorites", systemImage: "heart", value: Section.favorites) {
            Screens { SourceView(source: .favorites) }
        }
        Tab("To Review", systemImage: "square.on.square", value: Section.reviews) {
            Screens { ReviewsView() }
        }
        .badge(library.state.reviews.count)
        Tab("Recently Deleted", systemImage: "trash", value: Section.trash) {
            Screens { SourceView(source: .trashed) }
        }
    }

    #if os(macOS)
        private static let countsAlbums = true
    #else
        // Any badge puts a red dot on the button of a closed sidebar. It's only
        // for what waits in To Review.
        private static let countsAlbums = false
    #endif

    @TabContentBuilder<Section> private var albumTabs: some TabContent<Section> {
        ForEach(groups) { group in tabs(of: group) }
    }

    @TabContentBuilder<Section> private func tabs(of group: Group) -> some TabContent<Section> {
        TabSection(group.title) {
            ForEach(group.albums) { album in
                Tab(album.name, systemImage: "photo.stack", value: Section.album(album.id)) {
                    Screens { AlbumView(id: album.id) }
                }
                .badge(Self.countsAlbums ? library.photos(in: .album(album.id)).count : 0)
            }
        }
        .sectionActions {
            Button("New Album…", systemImage: "plus") { library.making = .init(parent: group.folder) }
        }
    }

    private struct Group: Identifiable {
        /// Nil for the albums in no folder.
        var folder: EntityID?
        var title: String
        var albums: [Album]

        var id: String { folder ?? "top" }
    }

    /// The sidebar has no folders in folders: every folder is a section with
    /// the albums in it.
    private var groups: [Group] {
        var groups: [Group] = []
        func add(_ folder: Album?, path: String, depth: Int) {
            let children = library.state.albums(in: folder?.id)
            let albums = children.filter { $0.kind == .album }
            if !albums.isEmpty { groups.append(Group(folder: folder?.id, title: path, albums: albums)) }
            guard depth < 8 else { return }
            for child in children where child.kind == .folder {
                add(child, path: folder == nil ? child.name : "\(path) / \(child.name)", depth: depth + 1)
            }
        }
        add(nil, path: "Albums", depth: 0)
        return groups
    }
}

/// A section's own stack of screens.
struct Screens<Content: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    /// Whether this section shows what a widget links to.
    var followsLinks = false
    /// Whether SyncKit's screens are on the first one. They bring their own
    /// colors: the app's text color would make their buttons hard to read.
    var hasSharedParts = false
    @ViewBuilder var content: Content
    @State private var path = Launch.route.map { [$0] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if hasSharedParts { content } else { content.foregroundStyle(Design.ink) }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .settings: SettingsView()
                case .sync: SyncPage()
                default: screen(for: route).foregroundStyle(Design.ink)
                }
            }
        }
        .onChange(of: library.isLoaded ? app.link : nil, initial: true) { _, link in
            guard followsLinks, let link else { return }
            path = library.screens(for: link)
            app.link = nil
        }
    }

    @ViewBuilder private func screen(for route: Route) -> some View {
        switch route {
        case .photo(let id, let source): PhotoView(first: id, source: source).id(id)
        case .album(let id): AlbumView(id: id)
        case .albums: AlbumsView(folder: nil)
        case .person(let id): SourceView(source: .person(id))
        case .people: PeopleView()
        case .memory(let id): MemoryView(id: id)
        case .memories: MemoriesView()
        case .grid(let source): SourceView(source: source)
        case .reviews: ReviewsView()
        case .review(let id): ReviewView(id: id)
        case .settings, .sync: EmptyView()
        }
    }
}

/// At the bottom of the sidebar: when it last synced, and how much there is.
private struct SidebarSync: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        #if os(macOS)
            SettingsLink { texts }.buttonStyle(.plain)
        #else
            texts
        #endif
    }

    /// Nil in a build that can't sync, also when the library did before.
    private var syncing: SyncModel? { app.canSync ? app.syncing : nil }

    private var texts: some View {
        TimelineView(.everyMinute) { _ in
            // The sidebar would show only the icon of a label.
            HStack(spacing: 10) {
                Image(systemName: Words.symbol(library.state.sync, syncing)).foregroundStyle(Design.accentText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Words.sync(library.state.sync, syncing))
                    Text("\(Words.photos(library.index.grid.count)), \(Words.bytes(library.state.sync.libraryBytes))")
                }
            }
            .font(.caption)
            .foregroundStyle(Design.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .contentShape(.rect)
        }
    }
}

/// How far an import is.
struct ImportBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if let progress = library.importing { banner(progress.done, progress.total) }
        if let photos = app.photosImport, photos.isCopying, let progress = photos.progress {
            banner(progress.done, progress.total)
        }
    }

    private func banner(_ done: Int, _ total: Int) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: Double(done), total: Double(max(1, total)))
                .progressViewStyle(.circular)
                .controlSize(.small)
            Text("Importing \(done.formatted()) of \(total.formatted())")
                .font(.callout.weight(.medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect()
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
            .onChange(of: library.isLoaded, initial: true) {
                if Launch.asksWho, let group = library.state.faceGroups.first {
                    library.asking = FaceQuestion(kind: .who(likely: group.likely), faces: group.faces)
                }
                guard library.isLoaded, case .person(let id) = Launch.route else { return }
                let person = library.index.people[id]
                if Launch.linksContact { library.linking = person }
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
