import GalleryModel
import SwiftUI

/// The albums and folders at the top, or in one folder.
struct AlbumsView: View {
    @Environment(LibraryModel.self) private var library
    let folder: EntityID?

    var body: some View {
        let albums = library.state.albums(in: folder)
        let single = albums.filter { $0.kind == .album }
        List {
            // Every folder is a card with what's in it.
            ForEach(albums.filter { $0.kind == .folder }) { folder in
                Section {
                    row(folder)
                    ForEach(library.state.albums(in: folder.id)) { row($0).padding(.leading, 18) }
                }
            }
            if !single.isEmpty { Section { ForEach(single) { row($0) } } }
        }
        #if os(iOS)
            .listSectionSpacing(12)
        #else
            // Otherwise the Mac often cuts the rows off when the page opens.
            .environment(\.defaultMinListRowHeight, 68)
        #endif
        .scrollContentBackground(.hidden)
        .background(Design.background)
        .overlay {
            if albums.isEmpty {
                ContentUnavailableView(
                    "No albums yet", systemImage: "rectangle.stack",
                    description: Text("An album holds photos, and a folder holds albums."))
            }
        }
        .navigationTitle(folder.flatMap { library.index.albums[$0]?.name } ?? "Albums")
        .toolbar {
            ToolbarItem {
                Menu("New", systemImage: "plus") { NewAlbumButtons(folder: folder) }
            }
        }
        .settingsButton(isShown: folder == nil)
    }

    private func row(_ album: Album) -> some View {
        NavigationLink(value: Route.album(album.id)) { AlbumRow(album: album) }
            .listRowBackground(Design.card)
            .contextMenu { AlbumActions(album: album) }
    }
}

/// An album's photos, or what's in a folder.
struct AlbumView: View {
    @Environment(LibraryModel.self) private var library
    let id: EntityID

    var body: some View {
        if let album = library.index.albums[id] {
            Group {
                switch album.kind {
                case .album: SourceView(source: .album(id))
                case .folder: AlbumsView(folder: id)
                }
            }
            .toolbar {
                ToolbarItem { Menu("Album", systemImage: "ellipsis") { AlbumActions(album: album) } }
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
        guard album.kind == .folder else { return Words.photos(library.photos(in: .album(album.id)).count) }
        let inside = library.state.albums(in: album.id).count
        return inside == 1 ? "1 album" : "\(inside) albums"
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
            Text(Words.photos(library.photos(in: .album(album.id)).count)).font(.caption).foregroundStyle(Design.ink2)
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
    var willMake: () -> Void = {}

    var body: some View {
        Button("New Album…", systemImage: "rectangle.stack") { make(.album) }
        Button("New Folder…", systemImage: "folder.badge.plus") { make(.folder) }
    }

    private func make(_ kind: Album.Kind) {
        willMake()
        library.making = .init(kind: kind, parent: folder)
    }
}

/// Move, rename, export and delete, for menus.
struct AlbumActions: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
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
