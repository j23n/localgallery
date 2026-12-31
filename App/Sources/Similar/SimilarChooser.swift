import GalleryModel
import SwiftUI

/// Goes through the photos of a group to pick those to keep. Every photo shows
/// in the same place and stays zoomed, so that small differences stand out.
struct SimilarChooser: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var group: SimilarGroup.ID
    @State private var choice: SimilarChoice?
    @State private var isZoomed = false
    @State private var asksToDeleteAll = false
    /// Without the focus, the keys wouldn't reach the screen.
    @FocusState private var isFocused: Bool

    init(group: SimilarGroup.ID) { _group = State(initialValue: group) }

    var body: some View {
        // A view of its own that stays from group to group and keeps the focus.
        ZStack {
            if let choice, let photo = library.index.photos[choice.current] {
                VStack(spacing: 12) {
                    picture(photo)
                    strip(choice)
                    buttons(choice)
                }
                .padding(.bottom, 12)
            } else if library.isLoaded {
                ContentUnavailableView("You chose from these already", systemImage: "square.stack.3d.down.right")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) { press { $0.move(-1) } }
        .onKeyPress(.rightArrow) { press { $0.move(1) } }
        .onKeyPress(.space, phases: .down) { _ in press { $0.toggle() } }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .task(id: group) { await takeFocus() }
        .withoutTabBar()
        .inlineTitle()
        .navigationTitle(choice.map { "\($0.place + 1) of \($0.photos.count)" } ?? "Similar Photos")
        .toolbar {
            if let choice {
                ToolbarItem {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Keep All", systemImage: "checkmark.circle") { settle(keep: choice.photos, trash: []) }
                        Button("Delete All…", systemImage: "trash", role: .destructive) { asksToDeleteAll = true }
                    }
                }
            }
        }
        .alert(
            "Delete all \(Words.photos(choice?.photos.count ?? 0))?", isPresented: $asksToDeleteAll, presenting: choice
        ) { choice in
            Button("Cancel", role: .cancel) {}
            Button("Delete All", role: .destructive) { settle(keep: [], trash: choice.photos) }
        } message: { _ in
            Text("They stay in Recently Deleted for 30 days.")
        }
        .onChange(of: library.isLoaded, initial: true) { open(group) }
    }

    /// The list or the sidebar can still have the focus while the screen comes
    /// in, so it asks again until it has it.
    private func takeFocus() async {
        for _ in 0..<20 {
            isFocused = true
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil, !isFocused else { return }
        }
    }

    private func open(_ id: SimilarGroup.ID) {
        guard library.isLoaded, choice == nil || id != group else { return }
        group = id
        let photos = library.state.similar.first { $0.id == id }?.photos ?? []
        choice = SimilarChoice(photos.compactMap { library.index.photos[$0] })
    }

    // MARK: The photo

    private func picture(_ photo: Photo) -> some View {
        ZoomView(isZoomed: $isZoomed) {
            PictureView(key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
        }
        // Another group starts without the zoom of the last one.
        .id(group)
        .accessibilityElement()
        .accessibilityLabel("Photo \((choice?.place ?? 0) + 1) of \(choice?.photos.count ?? 0)")
        .accessibilityAddTraits(.isImage)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                let way = value.translation.width
                if abs(way) > abs(value.translation.height) { choice?.move(way < 0 ? 1 : -1) }
            }, isEnabled: !isZoomed
        )
        .overlay(alignment: .bottomTrailing) { pick }
        .task(id: photo.id) {
            for id in choice?.neighbors ?? [] {
                guard !Task.isCancelled, let next = library.index.photos[id] else { return }
                _ = try? await library.pictures.bitmap(PictureKey(next, size: .preview))
            }
        }
    }

    private func press(_ change: (inout SimilarChoice) -> Void) -> KeyPress.Result {
        guard var new = choice else { return .ignored }
        change(&new)
        choice = new
        return .handled
    }

    private var pick: some View {
        let isPicked = choice?.isPicked ?? false
        return Button {
            choice?.toggle()
        } label: {
            Label(isPicked ? "Keeping" : "Keep", systemImage: isPicked ? "checkmark.circle.fill" : "circle")
                .font(.body.weight(.semibold))
                .foregroundStyle(Design.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(isPicked ? Design.accent : Design.card, in: .capsule)
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .padding(14)
        .accessibilityLabel("Keep")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    // MARK: The other photos

    private func strip(_ choice: SimilarChoice) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(choice.photos.compactMap { library.index.photos[$0] }) { photo in cell(photo, choice) }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.never)
            .frame(height: 68)
            .onChange(of: choice.current) { _, current in withAnimation { scroll.scrollTo(current, anchor: .center) } }
        }
    }

    private func cell(_ photo: Photo, _ choice: SimilarChoice) -> some View {
        let isCurrent = photo.id == choice.current
        let isPicked = choice.picked.contains(photo.id)
        return Button {
            self.choice?.current = photo.id
        } label: {
            ThumbView(photo: photo, radius: 8)
                .frame(width: 62, height: 62)
                .opacity(isPicked || isCurrent ? 1 : 0.65)
                .overlay {
                    if isCurrent { RoundedRectangle(cornerRadius: 8).strokeBorder(Design.accent, lineWidth: 3) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isPicked {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Design.ink, Design.accent)
                            .padding(4)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo \((choice.photos.firstIndex(of: photo.id) ?? 0) + 1)")
        .accessibilityValue(isPicked ? "Keeping" : "")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: Done

    private func buttons(_ choice: SimilarChoice) -> some View {
        let deletesAll = choice.keep.isEmpty
        return Button(action(choice)) {
            if deletesAll { asksToDeleteAll = true } else { settle(keep: choice.keep, trash: choice.trash) }
        }
        .buttonStyle(MainButtonStyle(isWide: true, isDestructive: deletesAll))
        .frame(maxWidth: 420)
        .padding(.horizontal, 16)
    }

    /// What the main button does. It asks before it deletes everything.
    private func action(_ choice: SimilarChoice) -> String {
        if choice.keep.isEmpty { return "Delete All…" }
        return choice.trash.isEmpty ? "Keep All" : "Keep \(choice.keep.count), Delete \(choice.trash.count)"
    }

    /// Goes on with the next group, or back after the last one.
    private func settle(keep: [EntityID], trash: [EntityID]) {
        let groups = library.similarGroups.map(\.id)
        let place = groups.firstIndex(of: group) ?? 0
        let next = (groups.dropFirst(place + 1) + groups.prefix(place)).first
        Task {
            guard await library.perform(.chooseSimilar(keep: keep, trash: trash)) else { return }
            if let next {
                isZoomed = false
                open(next)
            } else {
                dismiss()
            }
        }
    }
}
