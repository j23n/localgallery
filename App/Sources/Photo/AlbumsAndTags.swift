import GalleryModel
import SwiftUI

/// The albums that a photo is in, in its details.
struct AlbumsPart: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let open: (Route) -> Void
    @State private var isAdding = false

    var body: some View {
        DetailsPart(title: "Albums") {
            AddButton("Add to Album…") { isAdding = true }
        } content: {
            if !albums.isEmpty {
                Flow {
                    ForEach(albums) { album in
                        Chip(title: album.name) {
                            Button("Open Album", systemImage: "rectangle.stack") { open(.album(album.id)) }
                            Button("Remove from Album", systemImage: "minus.circle", role: .destructive) {
                                library.send(.removeFromAlbum(album.id, [photo.id]))
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isAdding) { AlbumPicker { library.send(.addToAlbum($0, [photo.id])) } }
    }

    private var albums: [Album] {
        library.state.albums.filter { $0.kind == .album && $0.photos.contains(photo.id) }.sorted { $0.name < $1.name }
    }
}

/// A photo's tags, in its details.
struct TagsPart: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let open: (Route) -> Void
    @State private var isAdding = Launch.addsTag

    var body: some View {
        DetailsPart(title: "Tags") {
            AddButton("Add a Tag") { isAdding = true }
                .popover(isPresented: $isAdding) { TagSheet(photo: photo) { isAdding = false } }
        } content: {
            if !photo.tags.isEmpty {
                Flow { ForEach(photo.tags, id: \.self, content: chip) }
            }
        }
    }

    private func chip(_ tag: String) -> some View {
        let isFound = photo.foundTags.contains(tag)
        return Chip(title: TagList.name(of: tag), isFound: isFound) {
            Section(isFound ? "\(Words.tag(tag)), found by LocalGallery" : Words.tag(tag)) {
                if isFound {
                    Button("Keep This Tag", systemImage: "checkmark") { library.send(.addTag([photo.id], tag)) }
                }
                Button("Show Photos with This Tag", systemImage: "photo.on.rectangle") { open(.grid(.tag(tag))) }
                Button("Remove Tag", systemImage: "minus.circle", role: .destructive) {
                    library.send(.removeTag([photo.id], tag))
                }
            }
        }
    }
}

/// A popover, or a sheet on an iPhone, that asks for a tag and suggests those
/// in the library.
private struct TagSheet: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let close: () -> Void
    @State private var known = TagList()
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a Tag").font(.headline)
                TextField("Tag", text: $text, prompt: Text("Tag"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($isTyping)
                    .onSubmit { add(known.tag(for: text)) }
                ForEach(suggestions, id: \.self) { tag in
                    Button {
                        add(tag)
                    } label: {
                        Text(Words.tag(tag)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                if isNew {
                    Button("New Tag “\(Words.tag(known.tag(for: text)))”", systemImage: "plus") {
                        add(known.tag(for: text))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Design.accentText)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 260, idealWidth: 280, minHeight: 260, idealHeight: 320)
        .foregroundStyle(Design.ink)
        .background(Design.background)
        // Or a sheet is white in the corners beside the keyboard.
        .presentationBackground(Design.background)
        .presentationDetents([.medium, .large])
        .onAppear { isTyping = true }
        .task {
            let photos = library.state.photos
            known = await Task.detached { TagList(photos) }.value
        }
    }

    private var suggestions: [String] { Array(known.matching(text, without: photo.tags).prefix(8)) }

    /// Whether the text isn't a tag of the library yet.
    private var isNew: Bool {
        let tag = known.tag(for: text)
        return !tag.isEmpty && !known.tags.contains(tag)
    }

    private func add(_ tag: String) {
        if !tag.isEmpty { library.send(.addTag([photo.id], tag)) }
        close()
    }
}
