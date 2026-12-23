import GalleryModel
import SwiftUI

extension View {
    /// Adds a Select button to a grid, and what can be done with the picked photos.
    func selecting(_ selection: Binding<Set<EntityID>?>, in source: PhotoSource) -> some View {
        modifier(Selecting(selection: selection, source: source))
    }
}

private struct Selecting: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Binding var selection: Set<EntityID>?
    let source: PhotoSource
    @State private var isPickingAlbum = false
    @State private var isErasing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem {
                    Button(selection == nil ? "Select" : "Done") { selection = selection == nil ? [] : nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selection != nil { bar }
            }
            .sheet(isPresented: $isPickingAlbum) {
                AlbumPicker { album in finish(.addToAlbum(album, ids)) }
            }
            .confirmationDialog("Erase \(Words.photos(ids.count)) from all your devices?", isPresented: $isErasing) {
                Button("Erase", role: .destructive) { finish(.erase(ids)) }
            } message: {
                Text("This can’t be undone.")
            }
    }

    private var ids: [EntityID] {
        // In the grid's order, so an album gets them that way.
        let picked = selection ?? []
        return library.photos(in: source).map(\.id).filter(picked.contains)
    }

    private var bar: some View {
        HStack(spacing: 22) {
            if source == .trashed {
                button("Put Back", "arrow.uturn.backward") { finish(.restore(ids)) }
                button("Erase", "trash") { isErasing = true }
            } else {
                button("Favorite", "heart") { finish(.setFavorite(ids, true)) }
                button("Add to Album", "rectangle.stack.badge.plus") { isPickingAlbum = true }
                if case .album(let album) = source {
                    button("Remove from Album", "rectangle.stack.badge.minus") {
                        finish(.removeFromAlbum(album, ids))
                    }
                }
                button(source == .hidden ? "Show" : "Hide", source == .hidden ? "eye" : "eye.slash") {
                    finish(.setHidden(ids, source != .hidden))
                }
                button("Delete", "trash") { finish(.trash(ids)) }
            }
            Text("\(selection?.count ?? 0)").monospacedDigit().foregroundStyle(Design.ink2)
                .accessibilityLabel("\(selection?.count ?? 0) selected")
        }
        .font(.title3)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .glassEffect()
        .padding(.bottom, 8)
    }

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
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Make Album") { make() }
            }
        }
        .frame(minWidth: 320, minHeight: 420)
    }

    private func make() {
        let id = "album:\(UUID().uuidString)"
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        Task {
            if await library.perform(.makeAlbum(id: id, name: title, kind: .album, parent: nil)) { pick(id) }
            dismiss()
        }
    }
}
