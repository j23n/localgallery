import GalleryModel
import SwiftUI

/// The albums and folders at the top, or in one folder.
struct AlbumsView: View {
    @Environment(LibraryModel.self) private var library
    let folder: EntityID?
    @State private var making: Album.Kind?
    @State private var name = ""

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
                Menu("New", systemImage: "plus") {
                    Button("New Album…", systemImage: "rectangle.stack") { making = .album }
                    Button("New Folder…", systemImage: "folder") { making = .folder }
                }
            }
        }
        .alert(
            making == .folder ? "New Folder" : "New Album",
            isPresented: Binding {
                making != nil
            } set: {
                if !$0 { making = nil }
            }
        ) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Make") { make(making ?? .album) }
        }
        .syncButton(isShown: folder == nil)
    }

    private func row(_ album: Album) -> some View {
        NavigationLink(value: Route.album(album.id)) { AlbumRow(album: album) }
            .listRowBackground(Design.card)
            .contextMenu { AlbumActions(album: album) }
    }

    private func make(_ kind: Album.Kind) {
        let title = name.trimmingCharacters(in: .whitespaces)
        name = ""
        guard !title.isEmpty else { return }
        library.send(.makeAlbum(id: "album:\(UUID().uuidString)", name: title, kind: kind, parent: folder))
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

private struct AlbumPicture: View {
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

/// Rename, move and delete, for menus.
struct AlbumActions: View {
    @Environment(LibraryModel.self) private var library
    let album: Album

    var body: some View {
        Menu("Move To", systemImage: "folder") {
            Button("Top Level") { library.send(.moveAlbum(album.id, parent: nil)) }
                .disabled(album.parent == nil)
            ForEach(folders) { folder in
                Button(folder.name) { library.send(.moveAlbum(album.id, parent: folder.id)) }
                    .disabled(folder.id == album.parent)
            }
        }
        Button("Rename…", systemImage: "pencil") { library.renaming = .album(album) }
        Button(album.kind == .folder ? "Delete Folder" : "Delete Album", systemImage: "trash", role: .destructive) {
            library.question = LibraryModel.Question(
                title: "Delete “\(album.name)”?",
                message: album.kind == .folder
                    ? "The albums in it are deleted too. Their photos stay in the library."
                    : "Its photos stay in the library.",
                action: "Delete", change: .deleteAlbum(album.id))
        }
    }

    private var folders: [Album] {
        library.state.albums.filter { $0.kind == .folder && !library.state.isAlbum($0.id, inside: album.id) }
            .sorted { $0.name < $1.name }
    }
}
