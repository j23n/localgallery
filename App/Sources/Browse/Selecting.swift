import GalleryModel
import SwiftUI

extension View {
    /// Adds Sort and Select buttons to a grid with photos, and what can be done with the picked ones.
    func selecting(_ selection: Binding<Set<EntityID>?>, in source: PhotoSource, isEmpty: Bool) -> some View {
        modifier(Selecting(selection: selection, source: source, isEmpty: isEmpty))
    }
}

private struct Selecting: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Binding var selection: Set<EntityID>?
    let source: PhotoSource
    let isEmpty: Bool
    @State private var isPickingAlbum = false
    @State private var isErasing = false
    @State private var placing: PlaceQuestion?
    @State private var shareAnchor = ShareAnchor()

    func body(content: Content) -> some View {
        content
            .toolbar {
                if !isEmpty, selection == nil { ToolbarItem { SortMenu(source: source) } }
                if !isEmpty || selection != nil {
                    ToolbarItem {
                        if selection == nil {
                            Button("Select", systemImage: "checkmark.circle") { selection = [] }.help("Select")
                        } else {
                            Button("Done") { selection = nil }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selection != nil {
                    VStack(spacing: 8) {
                        if case .person(let id) = source, let person = library.index.people[id] { notThem(person) }
                        bar
                    }
                    .padding(.bottom, 8)
                    .takesBottomRoom()
                }
            }
            .onEscape(selection != nil) { selection = nil }
            .sheet(isPresented: $isPickingAlbum) {
                AlbumPicker { album in finish(.addToAlbum(album, ids)) }
            }
            .sheet(item: $placing) { question in PlacePicker(question: question) { selection = nil } }
    }

    private var ids: [EntityID] {
        // In the grid's order, so an album gets them that way.
        let picked = selection ?? []
        return library.photos(in: source).map(\.id).filter(picked.contains)
    }

    private var bar: some View {
        // Six buttons and the number fit on the narrowest iPhone.
        HStack(spacing: 14) {
            if source == .trashed {
                button("Put Back", "arrow.uturn.backward") { finish(.restore(ids)) }
                button("Erase", "trash") { isErasing = true }
                    .confirmationDialog(
                        "Erase \(Words.photos(ids.count)) from all your devices?", isPresented: $isErasing,
                        titleVisibility: .visible
                    ) {
                        Button("Erase", role: .destructive) { finish(.erase(ids)) }
                    } message: {
                        Text("This can’t be undone.")
                    }
            } else {
                button("Favorite", "heart") { finish(.setFavorite(ids, true)) }
                button("Add to Album", "rectangle.stack.badge.plus") { isPickingAlbum = true }
                if case .album(let album) = source, library.index.albums[album]?.kind == .album {
                    button("Remove from Album", "rectangle.stack.badge.minus") {
                        finish(.removeFromAlbum(album, ids))
                    }
                }
                // An iPhone has no room for it.
                if LibraryView.hasSidebar {
                    button("Change Place", "mappin.and.ellipse") {
                        let places = Set(ids.compactMap { library.index.photos[$0]?.place })
                        placing = PlaceQuestion(photos: ids, place: places.count == 1 ? places.first : nil)
                    }
                }
                button(source == .hidden ? "Show" : "Hide", source == .hidden ? "eye" : "eye.slash") {
                    finish(.setHidden(ids, source != .hidden))
                }
                export
                    .task {
                        // Once the button is there.
                        guard Launch.shareTakes != nil, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                        share()
                    }
                button("Delete", "trash") { finish(.trash(ids)) }
            }
            Text("\(selection?.count ?? 0)").monospacedDigit().foregroundStyle(Design.ink2)
                .accessibilityLabel("\(selection?.count ?? 0) selected")
        }
        .font(.title3)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect()
    }

    /// For photos that the person isn't on.
    private func notThem(_ person: Person) -> some View {
        Button("Not \(person.name)…", systemImage: "person.crop.circle.badge.xmark") {
            library.wrongPhotos = WrongPhotos(
                person: person, photos: ids.compactMap { library.index.photos[$0] }, isDone: { selection = nil })
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .foregroundStyle(Design.accentText)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(.capsule)
        .glassEffect()
        .padding(.horizontal, 16)
        .disabled(ids.isEmpty)
    }

    /// On an iPhone or iPad, the share sheet has *Save to Files*.
    @ViewBuilder private var export: some View {
        #if os(iOS)
            button("Share", "square.and.arrow.up", action: share)
                .disabled(library.sharing.progress != nil)
                .anchorsShare(shareAnchor)
        #else
            Menu {
                Button("Share…", action: share)
                    .disabled(library.sharing.progress != nil)
                Button("Export to a Folder…", systemImage: "folder") {
                    library.toExport = .photos(ids)
                    selection = nil
                }
                .disabled(library.exporting != nil)
            } label: {
                // The frame is in the label, so all of it opens the menu.
                Label("Export", systemImage: "square.and.arrow.up")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .foregroundStyle(Design.accentText)
            .fixedSize()
            .help("Export")
            .disabled(ids.isEmpty)
            .anchorsShare(shareAnchor)
        #endif
    }

    private func share() { library.share(ids.compactMap { library.index.photos[$0] }, from: shareAnchor) }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Design.accentText)
            .frame(minWidth: 32, minHeight: 32)
            .contentShape(.rect)
            .help(title)
            .disabled(ids.isEmpty)
    }

    private func finish(_ change: LibraryChange) {
        library.send(change)
        selection = nil
    }
}

/// Picks an album to add photos to, or makes one.
struct AlbumPicker: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let pick: (EntityID) -> Void
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Button("New Album…", systemImage: "plus") { isNaming = true }
                ForEach(library.state.albums.filter { $0.kind == .album }.sorted { $0.name < $1.name }) { album in
                    Button {
                        pick(album.id)
                        dismiss()
                    } label: {
                        AlbumRow(album: album)
                    }
                }
            }
            .buttonStyle(.plain)
            .navigationTitle("Add to Album")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("New Album", isPresented: $isNaming) {
                NameField(name: $name)
                Button("Cancel", role: .cancel) {}
                Button("Make Album") { make() }.disabled(title.isEmpty)
            }
        }
        .frame(minWidth: 320, minHeight: 420)
    }

    private var title: String { name.trimmingCharacters(in: .whitespaces) }

    private func make() {
        let id = Album.newID()
        let title = title
        guard !title.isEmpty else { return }
        Task {
            if await library.perform(.makeAlbum(id: id, name: title, kind: .album, parent: nil)) { pick(id) }
            dismiss()
        }
    }
}
