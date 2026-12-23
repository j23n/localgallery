import GalleryMemories
import GalleryModel
import SwiftUI

/// All memories, not only today's.
struct MemoriesView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let memories = library.memories
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14)], spacing: 14) {
                ForEach(memories.all) { memory in
                    NavigationLink(value: Route.memory(memory.id)) { MemoryCard(memory: memory) }
                }
            }
            .buttonStyle(.plain)
            .padding(16)
            if !memories.hidden.isEmpty {
                Menu("\(memories.hidden.count) hidden") {
                    ForEach(memories.hidden) { memory in
                        Button("Show \(memory.title), \(memory.dates)") { library.send(memories.showAgain(memory)) }
                    }
                }
                .fixedSize()
                .padding()
            }
        }
        .background(Design.background)
        .overlay {
            if memories.isLoaded, memories.all.isEmpty {
                ContentUnavailableView(
                    "No memories yet", systemImage: "sparkles.rectangle.stack",
                    description: Text("They come from trips, days with many photos, and albums."))
            }
        }
        .navigationTitle("Memories")
    }
}

/// A memory's cover with its title.
struct MemoryCard: View {
    @Environment(LibraryModel.self) private var library
    let memory: Memory

    var body: some View {
        Color.clear
            .frame(height: 290)
            .overlay { MemoryCover(memory: memory) }
            .overlay(alignment: .bottomLeading) { MemoryTitle(memory: memory).padding(16) }
            .clipShape(.rect(cornerRadius: 20))
            .contentShape(.rect(cornerRadius: 20))
            .shadow(color: .black.opacity(0.1), radius: 7, y: 4)
            .accessibilityElement(children: .combine)
            .contextMenu { MemoryActions(memory: memory) }
    }
}

/// The photos of a memory, under its cover.
struct MemoryView: View {
    @Environment(LibraryModel.self) private var library
    let id: Memory.ID

    var body: some View {
        if let memory = library.memories[id] {
            SourceView(source: .memory(id))
                .inlineTitle()
                .toolbar {
                    ToolbarItem { Menu("Memory", systemImage: "ellipsis") { MemoryActions(memory: memory) } }
                }
        } else if library.memories.isLoaded {
            ContentUnavailableView("This memory isn’t there anymore", systemImage: "sparkles.rectangle.stack")
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Over a memory's grid: the cover, the title and Play.
struct MemoryHeader: View {
    @Environment(LibraryModel.self) private var library
    let id: Memory.ID

    var body: some View {
        if let memory = library.memories[id] {
            Color.clear
                .frame(height: 340)
                .overlay { MemoryCover(memory: memory) }
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 16) {
                        MemoryTitle(memory: memory, isLarge: true)
                        Spacer(minLength: 0)
                        PlayButton(memory: memory, isAutomatic: Launch.plays).buttonStyle(MainButtonStyle())
                    }
                    .padding(20)
                }
                .clipShape(.rect(cornerRadius: Self.radius))
                .padding(Self.margin)
        }
    }

    #if os(macOS)
        private static let radius: CGFloat = 20
        private static let margin: CGFloat = 16
    #else
        private static let radius: CGFloat = 0
        private static let margin: CGFloat = 0
    #endif
}

/// Darker at the bottom, for white text.
private struct MemoryCover: View {
    @Environment(LibraryModel.self) private var library
    let memory: Memory

    var body: some View {
        ZStack {
            if let cover = library.index.photos[memory.cover] {
                Color.clear.overlay { PictureView(key: PictureKey(cover, size: .preview), placeholder: .thumb) }
            } else {
                Design.grouped
            }
            LinearGradient(
                stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.7), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct MemoryTitle: View {
    let memory: Memory
    var isLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(memory.title)
                .font(.system(isLarge ? .largeTitle : .title2, design: .serif).weight(.medium))
                .italic()
                .lineLimit(3)
            Text("\(memory.dates) · \(Words.photos(memory.photos.count))").font(isLarge ? .callout : .caption)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
    }
}

/// Play and hide, for menus.
struct MemoryActions: View {
    @Environment(LibraryModel.self) private var library
    let memory: Memory

    var body: some View {
        PlayButton(memory: memory)
        Button("Hide Memory", systemImage: "eye.slash") { library.send(library.memories.hide(memory)) }
    }
}

/// Starts the slideshow: over everything on iPhone and iPad, in a window of
/// its own on the Mac.
struct PlayButton: View {
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #else
        @Environment(LibraryModel.self) private var library
    #endif
    let memory: Memory
    /// Plays as soon as the button is there.
    var isAutomatic = false

    var body: some View {
        Button("Play", systemImage: "play.fill", action: play)
            .onAppear { if isAutomatic { play() } }
    }

    private func play() {
        #if os(macOS)
            openWindow(id: SlideshowView.window, value: memory.id)
        #else
            library.playing = memory
        #endif
    }
}
