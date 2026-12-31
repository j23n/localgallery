import GalleryModel
import SwiftUI
import SyncKitUI
import UniformTypeIdentifiers

/// The sections in the sidebar on iPad and Mac, and all albums and folders as a
/// tree. They can be dragged into each other and between their neighbors. A
/// folder shows the photos of everything in it, so the tree is only here.
struct Sidebar: View {
    @Environment(LibraryModel.self) private var library
    @Binding var section: LibraryView.Section?
    @AppStorage(OpenFolders.key) private var open = OpenFolders()
    @State private var drag = AlbumDrag()
    /// The arrow keys open and close folders only while the list has it.
    @FocusState private var isFocused: Bool

    var body: some View {
        List(selection: $section) {
            Section {
                row("Photos", "photo.on.rectangle", .photos)
                row("Collections", "rectangle.stack", .collections)
                row("People", "person.crop.circle", .people)
                row("Places", "map", .places)
                row("Favorites", "heart", .favorites)
            }
            Section("Utilities") {
                row("Similar Photos", "square.stack.3d.down.right", .similar, badge: library.state.similar.count)
                row("Missing Places", "mappin.slash", .missingPlaces, badge: library.missing.found.suggested.count)
                row("To Review", "square.on.square", .reviews, badge: library.state.reviews.count)
                row("Recently Deleted", "trash", .trash)
            }
            Section {
                ForEach(rows) { row in
                    SidebarAlbum(row: row, open: $open, drag: drag) {
                        section = .album(row.id)
                        isFocused = true
                    }
                    .tag(LibraryView.Section.album(row.id))
                }
                // A place to drop behind the last folder while it's open.
                Color.clear
                    .frame(height: 24)
                    .dropsAlbums(at: AlbumDrag.end, drag) { _ in AlbumSpot() }
                    .selectionDisabled()
                    .accessibilityHidden(true)
            } header: {
                header
            }
        }
        .listStyle(.sidebar)
        // Or the Mac's title bar has another color over it.
        .scrollContentBackground(.hidden)
        .focused($isFocused)
        .onKeyPress(.rightArrow) { setOpen(true) }
        .onKeyPress(.leftArrow) { setOpen(false) }
        .safeAreaBar(edge: .bottom) { SidebarSync() }
        .onChange(of: isGone) { if isGone { section = .collections } }
    }

    /// The tag comes last. The list doesn't find it under a badge, and then a
    /// click on the row does nothing.
    private func row(
        _ title: String, _ symbol: String, _ section: LibraryView.Section, badge: Int = 0
    ) -> some View {
        Label(title, systemImage: symbol).badge(badge).tag(section)
    }

    private var header: some View {
        HStack {
            Text("Albums")
            Spacer()
            Menu("New", systemImage: "plus") { NewAlbumButtons(folder: nil) }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .contentShape(.rect)
        .dropsAlbums(at: AlbumDrag.start, drag) { id in
            AlbumSpot(before: library.state.albums(in: nil).first { $0.id != id }?.id)
        }
    }

    /// What shows of the tree: a closed folder hides what's in it.
    private var rows: [AlbumTreeRow] {
        func rows(_ nodes: [AlbumNode], depth: Int) -> [AlbumTreeRow] {
            nodes.flatMap { node in
                [AlbumTreeRow(node: node, depth: depth)]
                    + (open.contains(node.id) ? rows(node.children, depth: depth + 1) : [])
            }
        }
        return rows(library.state.albumTree(), depth: 0)
    }

    /// The album or folder that's open.
    private var selected: EntityID? {
        if case .album(let id) = section { id } else { nil }
    }

    private var isGone: Bool { library.isLoaded && selected.map { library.index.albums[$0] == nil } ?? false }

    private func setOpen(_ isOpen: Bool) -> KeyPress.Result {
        guard let selected, library.index.albums[selected]?.kind == .folder, open.contains(selected) != isOpen else {
            return .ignored
        }
        withAnimation { open.set(selected, isOpen) }
        return .handled
    }
}

/// The folders in the tree that show what's in them, on this device.
struct OpenFolders: RawRepresentable, Equatable {
    static let key = "openFolders"
    private var ids: Set<EntityID>

    init() { ids = [] }
    init(rawValue: String) { ids = Set(rawValue.split(separator: ",").map(String.init)) }

    var rawValue: String { ids.sorted().joined(separator: ",") }

    func contains(_ id: EntityID) -> Bool { ids.contains(id) }

    mutating func set(_ id: EntityID, _ isOpen: Bool) {
        if isOpen { ids.insert(id) } else { ids.remove(id) }
    }
}

private struct SidebarAlbum: View {
    @Environment(LibraryModel.self) private var library
    let row: AlbumTreeRow
    @Binding var open: OpenFolders
    let drag: AlbumDrag
    let select: () -> Void
    @State private var height: CGFloat = 0

    private var album: Album { row.album }
    private var isFolder: Bool { album.kind == .folder }
    private var isOpen: Bool { isFolder && open.contains(album.id) }
    private var target: RowPart? { drag.target?.row == album.id ? drag.target?.part : nil }

    var body: some View {
        HStack(spacing: 4) {
            Label(album.name, systemImage: isFolder ? "folder" : "photo.stack").lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                #if os(macOS)
                    // A row that can be dragged takes the click from the list.
                    .simultaneousGesture(TapGesture().onEnded(select))
                #endif
            if !row.isEmpty { FolderArrow(id: album.id, open: $open) }
        }
        .padding(.leading, indent)
        .badge(isFolder ? 0 : library.index.photoCounts[album.id] ?? 0)
        .padding(.vertical, Self.gap / 2)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
        .overlay(alignment: target == .top ? .top : .bottom) { mark }
        .onDrag {
            drag.moved = album.id
            return AlbumDrag.item(album.id)
        } preview: {
            Label(album.name, systemImage: isFolder ? "folder" : "photo.stack").padding(8)
        }
        .onDrop(
            of: [.galleryAlbum],
            delegate: AlbumDrop(
                drag: drag, row: album.id,
                part: { RowPart(y: $0.y, height: height, isFolder: isFolder) },
                spot: { library.state.spot(for: $0, on: album.id, $1, isOpen: isOpen && !row.isEmpty) },
                move: move)
        )
        .contextMenu {
            AlbumActions(album: album)
        }
        // A folder opens when something is held over it.
        .task(id: target) {
            guard target == .middle, !isOpen, (try? await Task.sleep(for: .milliseconds(800))) != nil else { return }
            withAnimation { open.set(album.id, true) }
        }
        .padding(.vertical, -Self.gap / 2)
    }

    /// The room between two rows, which the list keeps free. Half of it belongs
    /// to each, so that a drop there counts.
    #if os(macOS)
        private static let gap: CGFloat = 14
    #else
        private static let gap: CGFloat = 20
    #endif

    private var indent: CGFloat { CGFloat(row.depth) * 16 }

    /// Where the dragged album would land.
    @ViewBuilder private var mark: some View {
        switch target {
        case .middle:
            RoundedRectangle(cornerRadius: 6).fill(Design.accent.opacity(0.3)).padding(.horizontal, -4)
                .allowsHitTesting(false)
        case .top, .bottom:
            let isInside = target == .bottom && isOpen && !row.isEmpty
            Capsule().fill(Design.accentText).frame(height: 2).padding(.leading, indent + (isInside ? 16 : 0))
                .allowsHitTesting(false)
        case nil: EmptyView()
        }
    }

    private func move(_ id: EntityID, to spot: AlbumSpot) {
        library.send(.moveAlbum(id, to: spot))
        if let parent = spot.parent { open.set(parent, true) }
    }
}

/// What's being dragged in the sidebar, and where it would land.
@MainActor @Observable
final class AlbumDrag {
    struct Target: Equatable {
        var row: String
        var part: RowPart
    }

    /// The rows before the first album and after the last one.
    static let start = "start"
    static let end = "end"

    var moved: EntityID?
    var target: Target?

    /// Only this app can take it.
    static func item(_ id: EntityID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: .galleryAlbum, visibility: .ownProcess) { done in
            done(Data(id.utf8), nil)
            return nil
        }
        return provider
    }
}

extension UTType {
    /// An album or a folder that's dragged. The app's Info.plist declares it.
    static let galleryAlbum = UTType(exportedAs: "com.j23n.localgallery.album")
}

private struct AlbumDrop: DropDelegate {
    let drag: AlbumDrag
    let row: String
    let part: (CGPoint) -> RowPart
    let spot: (EntityID, RowPart) -> AlbumSpot?
    let move: (EntityID, AlbumSpot) -> Void

    func validateDrop(info: DropInfo) -> Bool { drag.moved != nil && info.hasItemsConforming(to: [.galleryAlbum]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let part = part(info.location)
        let isPossible = drag.moved.flatMap { spot($0, part) } != nil
        let target = isPossible ? AlbumDrag.Target(row: row, part: part) : nil
        if drag.target != target { drag.target = target }
        return DropProposal(operation: isPossible ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        if drag.target?.row == row { drag.target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            drag.moved = nil
            drag.target = nil
        }
        guard let id = drag.moved, let spot = spot(id, part(info.location)) else { return false }
        move(id, spot)
        return true
    }
}

/// For the places in the sidebar that aren't an album.
private struct DropsAlbums: ViewModifier {
    @Environment(LibraryModel.self) private var library
    let row: String
    let drag: AlbumDrag
    let spot: (EntityID) -> AlbumSpot

    func body(content: Content) -> some View {
        content
            .overlay(alignment: row == AlbumDrag.start ? .bottom : .top) {
                if drag.target?.row == row { Capsule().fill(Design.accentText).frame(height: 2) }
            }
            .onDrop(
                of: [.galleryAlbum],
                delegate: AlbumDrop(
                    drag: drag, row: row, part: { _ in .top },
                    spot: { id, _ in
                        let spot = spot(id)
                        return library.state.canMove(id, to: spot) ? spot : nil
                    },
                    move: { library.send(.moveAlbum($0, to: $1)) }))
    }
}

extension View {
    fileprivate func dropsAlbums(
        at row: String, _ drag: AlbumDrag, spot: @escaping (EntityID) -> AlbumSpot
    ) -> some View { modifier(DropsAlbums(row: row, drag: drag, spot: spot)) }
}

/// At the bottom of the sidebar: how sync is, and how much there is.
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

    private var texts: some View {
        // The row says how long ago the last sync was.
        TimelineView(.everyMinute) { _ in
            VStack(alignment: .leading, spacing: 4) {
                if let syncing = app.syncing { SyncStatusRow(model: syncing).labelStyle(FooterLabelStyle()) }
                Text("\(Words.photos(library.index.grid.count)), \(Words.bytes(library.state.sync.libraryBytes))")
                    .font(.caption)
                    .foregroundStyle(Design.ink2)
                    // Below the row's text, not its symbol.
                    .padding(.leading, FooterLabelStyle.textStart)
            }
            // The system also measures the sidebar at almost no width. A long
            // text would be so tall there that the window's content outgrows it.
            .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .contentShape(.rect)
        }
    }
}

/// Gives the symbol a fixed width, so that a line below can start where the
/// label's text does. Outside a list, a label's own look depends on the system.
private struct FooterLabelStyle: LabelStyle {
    private static let symbolWidth: CGFloat = 22, spacing: CGFloat = 8
    static let textStart = symbolWidth + spacing

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            configuration.icon.frame(width: Self.symbolWidth)
            configuration.title
        }
    }
}
