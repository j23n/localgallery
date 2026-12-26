import GalleryModel
import SwiftUI

/// All albums and folders as a tree: the page behind the albums in Collections.
/// An iPhone, which has no sidebar, has the tree only here.
struct AlbumsView: View {
    @Environment(LibraryModel.self) private var library
    @AppStorage(OpenFolders.key) private var open = OpenFolders()

    var body: some View {
        let tree = library.state.albumTree()
        let single = tree.filter { $0.album.kind == .album }
        Group {
            // On the Mac, rows that come into an empty list are only as high as
            // one line.
            if !tree.isEmpty {
                List {
                    // Every folder at the top is a card with what's in it.
                    ForEach(tree.filter { $0.album.kind == .folder }) { node in
                        Section { ForEach(rows(node, depth: 0)) { row($0) } }
                    }
                    if !single.isEmpty {
                        Section { ForEach(single) { row(AlbumTreeRow(node: $0, depth: 0)) } }
                    }
                }
                #if os(iOS)
                    .listSectionSpacing(12)
                #endif
                .scrollContentBackground(.hidden)
            } else if library.isLoaded {
                ContentUnavailableView(
                    "No albums yet", systemImage: "rectangle.stack",
                    description: Text("An album holds photos, and a folder holds albums."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
        .navigationTitle("Albums")
        .toolbar {
            ToolbarItem {
                Menu("New", systemImage: "plus") { NewAlbumButtons(folder: nil) }
            }
        }
        .settingsButton()
    }

    private func rows(_ node: AlbumNode, depth: Int) -> [AlbumTreeRow] {
        [AlbumTreeRow(node: node, depth: depth)]
            + (open.contains(node.id) ? node.children.flatMap { rows($0, depth: depth + 1) } : [])
    }

    private func row(_ row: AlbumTreeRow) -> some View {
        HStack(spacing: 8) {
            NavigationLink(value: Route.album(row.id)) { AlbumRow(album: row.album) }
                // The only arrows are those that open a folder in the tree.
                .navigationLinkIndicatorVisibility(.hidden)
            if !row.isEmpty { FolderArrow(id: row.id, open: $open) }
        }
        .padding(.leading, CGFloat(row.depth) * 18)
        .listRowBackground(Design.card)
        .contextMenu { AlbumActions(album: row.album) }
    }
}

/// An album or a folder where it stands in the tree.
struct AlbumTreeRow: Identifiable {
    let album: Album
    let depth: Int
    /// Whether nothing is in it, as in every album.
    let isEmpty: Bool

    var id: EntityID { album.id }

    init(node: AlbumNode, depth: Int) {
        album = node.album
        self.depth = depth
        isEmpty = node.children.isEmpty
    }
}

/// Opens and closes a folder in the tree.
struct FolderArrow: View {
    let id: EntityID
    @Binding var open: OpenFolders

    var body: some View {
        let isOpen = open.contains(id)
        Button {
            withAnimation { open.set(id, !isOpen) }
        } label: {
            Label(isOpen ? "Close Folder" : "Open Folder", systemImage: "chevron.right")
                .labelStyle(.iconOnly)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                #if os(iOS)
                    // Large enough for a finger, without making the row higher.
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
                    .padding(.vertical, -8)
                #endif
        }
        // Without a style of its own, a tap anywhere on the row would press it.
        .buttonStyle(.plain)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

/// An album's photos, or those of all albums in a folder.
struct AlbumView: View {
    @Environment(LibraryModel.self) private var library
    let id: EntityID

    var body: some View {
        if let album = library.index.albums[id] {
            SourceView(source: .album(id))
                .toolbar {
                    ToolbarItem {
                        Menu(album.kind == .folder ? "Folder" : "Album", systemImage: "ellipsis") {
                            AlbumActions(album: album)
                        }
                    }
                }
        } else {
            ContentUnavailableView("This album was deleted", systemImage: "rectangle.stack")
        }
    }
}

struct AlbumRow: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
        HStack(spacing: 14) {
            AlbumPicture(album: album)
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(album.name).font(.body.weight(.medium))
                Text(count).font(.subheadline).foregroundStyle(Design.ink2)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private var count: String {
        let photos = Words.photos(library.index.photoCounts[album.id] ?? 0)
        guard album.kind == .folder else { return photos }
        let inside = library.state.albums(in: album.id).count
        return "\(inside == 1 ? "1 album" : "\(inside) albums"), \(photos)"
    }
}

struct AlbumCard: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumPicture(album: album)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 14))
            Text(album.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(Words.photos(library.index.photoCounts[album.id] ?? 0)).font(.caption).foregroundStyle(Design.ink2)
        }
        .contentShape(.rect)
        .contextMenu { AlbumActions(album: album) }
    }
}

struct AlbumPicture: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
        if album.kind == .folder {
            Design.soft.overlay {
                Image(systemName: "folder").font(.title2).foregroundStyle(Design.accentText)
            }
        } else if let cover = library.cover(of: album) {
            ThumbView(photo: cover)
        } else {
            Design.grouped.overlay { Image(systemName: "photo").foregroundStyle(Design.ink3) }
        }
    }
}

/// Makes an album or a folder, for menus.
struct NewAlbumButtons: View {
    @Environment(LibraryModel.self) private var library
    /// Where it goes, or nil for the top.
    let folder: EntityID?
    @AppStorage(OpenFolders.key) private var open = OpenFolders()

    var body: some View {
        Button("New Album…", systemImage: "rectangle.stack") { make(.album) }
        Button("New Folder…", systemImage: "folder.badge.plus") { make(.folder) }
    }

    private func make(_ kind: Album.Kind) {
        // So that the new one shows in the tree.
        if let folder { open.set(folder, true) }
        library.making = .init(kind: kind, parent: folder)
    }
}

/// Move, rename, export and delete, for menus. A folder can get new albums.
struct AlbumActions: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
        if album.kind == .folder {
            NewAlbumButtons(folder: album.id)
            Divider()
        }
        Menu("Move To", systemImage: "folder") {
            Button("Top Level") { library.send(.moveAlbum(album.id, to: AlbumSpot())) }
                .disabled(album.parent == nil)
            ForEach(folders, id: \.id) { folder in
                Button(folder.path) { library.send(.moveAlbum(album.id, to: AlbumSpot(parent: folder.id))) }
                    .disabled(folder.id == album.parent)
            }
        }
        Button("Rename…", systemImage: "pencil") { library.renaming = .album(album) }
        Button("Export…", systemImage: "square.and.arrow.up") { library.toExport = .album(album.id) }
            .disabled(library.exporting != nil)
        if album.kind == .album {
            Button("Delete Album", systemImage: "trash", role: .destructive) {
                delete("Its photos stay in the library.")
            }
        } else if library.state.albums(in: album.id).isEmpty {
            Button("Delete Folder", systemImage: "trash", role: .destructive) { library.send(.removeFolder(album.id)) }
        } else {
            Button("Remove Folder, Keep Albums", systemImage: "folder.badge.minus") {
                library.send(.removeFolder(album.id))
            }
            Button("Delete Folder and Albums", systemImage: "trash", role: .destructive) {
                delete("The albums in it are deleted too. Their photos stay in the library.")
            }
        }
    }

    private func delete(_ message: String) {
        library.question = LibraryModel.Question(
            title: "Delete “\(album.name)”?", message: message, action: "Delete", change: .deleteAlbum(album.id))
    }

    /// The folders that it can go into, in the tree's order. The path tells
    /// apart those with the same name.
    private var folders: [(id: EntityID, path: String)] {
        func folders(_ nodes: [AlbumNode], path: String) -> [(id: EntityID, path: String)] {
            nodes.filter { $0.album.kind == .folder && $0.id != album.id }.flatMap { node in
                [(node.id, path + node.album.name)] + folders(node.children, path: path + node.album.name + " › ")
            }
        }
        return folders(library.state.albumTree(), path: "")
    }
}
