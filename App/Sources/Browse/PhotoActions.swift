import GalleryModel
import SwiftUI

extension View {
    /// The menu of a photo in a grid: right-click it on the Mac, or hold it on an iPhone or iPad.
    func photoMenu(_ photo: Photo, in source: PhotoSource, _ menu: PhotoMenu) -> some View {
        contextMenu { PhotoActions(photo: photo, source: source, menu: menu) }
            .background { if menu.shared == photo.id { Color.clear.anchorsShare(menu.shareAnchor) } }
    }

    /// What the photos' menus open. It's on the grid, because a menu is gone by then.
    func photoMenuSheets(_ menu: PhotoMenu) -> some View { modifier(PhotoMenuSheets(menu: menu)) }
}

/// What the menus of a grid's photos have open.
@MainActor @Observable
final class PhotoMenu {
    /// The photo to add to an album, while the person picks one.
    var forAlbum: Photo?
    /// The photo that gets a place, while the person picks it.
    var placing: PlaceQuestion?
    /// The photo that was shared last. The share sheet points to it.
    fileprivate(set) var shared: EntityID?
    @ObservationIgnored let shareAnchor = ShareAnchor()
}

/// What can be done with one photo: the same as with picked ones (`Selecting`).
private struct PhotoActions: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let source: PhotoSource
    let menu: PhotoMenu

    var body: some View {
        if photo.trashed != nil {
            Button("Put Back", systemImage: "arrow.uturn.backward") { library.send(.restore([photo.id])) }
            Divider()
            Button("Erase…", systemImage: "trash", role: .destructive) {
                library.question = LibraryModel.Question(
                    title: "Erase \(Words.photos(1)) from all your devices?", message: "This can’t be undone.",
                    action: "Erase", change: .erase([photo.id]))
            }
        } else {
            Button(
                photo.isFavorite ? "Remove from Favorites" : "Favorite",
                systemImage: photo.isFavorite ? "heart.slash" : "heart"
            ) { library.send(.setFavorite([photo.id], !photo.isFavorite)) }
            Button("Add to Album…", systemImage: "rectangle.stack.badge.plus") { menu.forAlbum = photo }
            Button(photo.place == nil ? "Add Place…" : "Change Place…", systemImage: "mappin.and.ellipse") {
                menu.placing = PlaceQuestion(photos: [photo.id], place: photo.place)
            }
            if case .album(let album) = source, library.index.albums[album]?.kind == .album {
                Button("Remove from Album", systemImage: "rectangle.stack.badge.minus") {
                    library.send(.removeFromAlbum(album, [photo.id]))
                }
            }
            Button(photo.isHidden ? "Show in Library" : "Hide", systemImage: photo.isHidden ? "eye" : "eye.slash") {
                library.send(.setHidden([photo.id], !photo.isHidden))
            }
            Button("Share…", systemImage: "square.and.arrow.up") {
                menu.shared = photo.id
                library.share([photo], from: menu.shareAnchor)
            }
            .disabled(library.sharing.progress != nil)
            #if os(macOS)
                // On an iPhone or iPad, the share sheet has *Save to Files*.
                Button("Export to a Folder…", systemImage: "folder") { library.toExport = .photos([photo.id]) }
                    .disabled(library.exporting != nil)
            #endif
            if case .person(let id) = source, let person = library.index.people[id] {
                Divider()
                PersonPhotoActions(person: person, photo: photo)
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { library.send(.trash([photo.id])) }
        }
    }
}

private struct PhotoMenuSheets: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Bindable var menu: PhotoMenu

    func body(content: Content) -> some View {
        content.sheet(item: $menu.forAlbum) { photo in
            AlbumPicker { album in library.send(.addToAlbum(album, [photo.id])) }
        }
        .sheet(item: $menu.placing) { PlacePicker(question: $0) }
    }
}
