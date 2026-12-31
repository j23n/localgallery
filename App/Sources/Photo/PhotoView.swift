import AVKit
import GalleryModel
import SwiftUI

/// One photo at a time, with its details and the editor.
struct PhotoView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let source: PhotoSource
    @State private var current: EntityID?
    @State private var nearby: NearbyPhotos
    /// While it moves, the pager keeps the photos it has.
    @State private var isScrolling = false
    @State private var isZoomed = false
    @State private var isEditing = Launch.edits
    @State private var showsDetails = Self.detailsAtStart
    /// Brings the versions in the details into view.
    @State private var showsVersions = false
    @State private var isPickingAlbum = false
    @State private var shareAnchor = ShareAnchor()
    /// Shows the faces on the photo, to name them.
    @State private var isMarking = Launch.marksFaces
    /// Without the focus, the arrow keys wouldn't reach the pager.
    @FocusState private var isPaging: Bool

    init(first: EntityID, source: PhotoSource) {
        self.source = source
        _current = State(initialValue: first)
        _nearby = State(initialValue: NearbyPhotos(around: first))
    }

    var body: some View {
        let photos = library.photos(in: source)
        Group {
            if isEditing, let photo {
                EditorView(photo: photo) { isEditing = false }
            } else {
                pager(photos)
            }
        }
        .withoutTabBar()
        .inlineTitle()
        .navigationTitle(isEditing ? "Edit Photo" : photo.map(title) ?? "Photo")
        .navigationSubtitle(photo.map { isEditing ? $0.name : $0.caption } ?? "")
        #if !os(macOS)
            // Light text over the black background, which has to reach under the
            // details' column too.
            .background(Design.dark, ignoresSafeAreaEdges: Design.darkEdges)
            .toolbarColorScheme(.dark, for: .navigationBar)
            // In a wide window, the bar reaches over the light details.
            .toolbarBackground(Design.dark, for: .navigationBar)
            .toolbarBackgroundVisibility(width == .regular && showsDetails ? .visible : .automatic, for: .navigationBar)
            .onAppear { app.isOnBlack = true }
            .onDisappear { app.isOnBlack = false }
        #endif
        .sheet(isPresented: $isPickingAlbum) {
            AlbumPicker { album in if let photo { library.send(.addToAlbum(album, [photo.id])) } }
        }
        .onChange(of: photos.map(\.id)) { before, now in
            // A deleted photo leaves its place to the next one.
            guard let current, !now.contains(current) else { return }
            let place = before.firstIndex(of: current) ?? 0
            if now.isEmpty { dismiss() } else { self.current = now[min(place, now.count - 1)] }
        }
    }

    private var photo: Photo? { current.flatMap { library.index.photos[$0] } }

    private func pager(_ photos: [Photo]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(nearby.part(of: photos)) { photo in
                    PhotoPage(
                        photo: photo, isOpen: photo.id == current,
                        isZoomed: photo.id == current ? $isZoomed : .constant(false), isMarking: isMarking
                    )
                    .containerRelativeFrame(.horizontal)
                    .frame(maxHeight: .infinity)
                }
            }
            .scrollTargetLayout()
        }
        #if os(macOS)
            .scrollTargetBehavior(PageSnapping())
        #else
            // Paging would stay between two photos when the iPhone is turned.
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        #endif
        .modifier(StaysOnPhoto(photo: current, nearby: nearby))
        // Or the photos next to it show through the sidebar.
        .mask { Rectangle().ignoresSafeArea(edges: Design.darkEdges) }
        .scrollPosition(id: $current)
        .onScrollPhaseChange { _, phase in
            isScrolling = phase != .idle
            follow(in: photos)
        }
        .onChange(of: current, initial: true) { follow(in: photos) }
        .scrollIndicators(.never)
        .scrollDisabled(isZoomed || isMarking)
        .modifier(PullsToClose(isEnabled: canPull, close: path.closeWithoutSlide))
        .background(Design.dark, ignoresSafeAreaEdges: Design.darkEdges)
        .overlay(alignment: .bottom) { SharingBar(isOnDark: true).padding(16) }
        .focusable()
        .focusEffectDisabled()
        .focused($isPaging)
        .onAppear { isPaging = true }
        .task {
            // Once the button is there.
            guard Launch.shareTakes != nil, (try? await Task.sleep(for: .seconds(1))) != nil, let photo else { return }
            library.share([photo], from: shareAnchor)
        }
        .onKeyPress(.leftArrow) { move(-1, in: photos) }
        .onKeyPress(.rightArrow) { move(1, in: photos) }
        .toolbar {
            if isMarking {
                // As a confirmation, or with a tint, its text would be dark on black.
                ToolbarItem(placement: .primaryAction) {
                    Button { isMarking = false } label: { Text("Done").foregroundStyle(Self.actionTint) }
                }
            } else if let photo {
                actions(photo)
            }
        }
        .inspector(isPresented: $showsDetails) {
            Group {
                if let photo {
                    PhotoInspector(photo: photo, showsVersions: $showsVersions, markFaces: markFaces, open: open)
                        .id(photo.id)
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 320, max: 420)
        }
    }

    /// A zoomed photo moves under the finger. On an iPhone, the details lie over
    /// the photo and close first.
    private var canPull: Bool { !isZoomed && !isMarking && !(width == .compact && showsDetails) }

    private func markFaces() {
        isZoomed = false
        isMarking = true
        // On an iPhone, the details cover the photo.
        if width == .compact { showsDetails = false }
    }

    private func open(_ route: Route) {
        // On an iPhone, the details would cover the new screen too.
        if width == .compact { showsDetails = false }
        path.open(route)
    }

    private func follow(in photos: [Photo]) {
        // Together with another open photo, the pager would stop at a wrong one.
        Task {
            guard !isScrolling else { return }
            var next = nearby
            next.follow(current, in: photos)
            if next != nearby { nearby = next }
        }
    }

    private func move(_ step: Int, in photos: [Photo]) -> KeyPress.Result {
        guard let current, let place = photos.firstIndex(where: { $0.id == current }),
            photos.indices.contains(place + step)
        else { return .ignored }
        isZoomed = false
        self.current = photos[place + step].id
        return .handled
    }

    @ToolbarContentBuilder private func actions(_ photo: Photo) -> some ToolbarContent {
        if photo.trashed != nil {
            bar { Button("Put Back", systemImage: "arrow.uturn.backward") { library.send(.restore([photo.id])) } }
        } else {
            bar {
                Button("Share", systemImage: "square.and.arrow.up") { library.share([photo], from: shareAnchor) }
                    .disabled(library.sharing.progress != nil)
                    .anchorsShare(shareAnchor)
                Button(
                    photo.isFavorite ? "Remove from Favorites" : "Favorite",
                    systemImage: photo.isFavorite ? "heart.fill" : "heart"
                ) { library.send(.setFavorite([photo.id], !photo.isFavorite)) }
                if photo.kind == .image {
                    Button("Edit", systemImage: "slider.horizontal.3") { isEditing = true }
                }
                #if os(iOS)
                    // The Mac has them beside the photo.
                    Button("Versions", systemImage: "clock.arrow.circlepath") {
                        showsVersions = true
                        showsDetails = true
                    }
                    .disabled(photo.edits.isEmpty)
                #endif
                Button("Delete", systemImage: "trash") { library.send(.trash([photo.id])) }
                    .keyboardShortcut(.delete, modifiers: .command)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Button("Add to Album…", systemImage: "rectangle.stack.badge.plus") { isPickingAlbum = true }
                if photo.canMarkFaces {
                    Button("Name Faces", systemImage: "person.crop.square", action: markFaces)
                }
                Button(photo.isHidden ? "Show in Library" : "Hide", systemImage: photo.isHidden ? "eye" : "eye.slash") {
                    library.send(.setHidden([photo.id], !photo.isHidden))
                }
                if photo.shownEdit != nil {
                    Button("Show Original", systemImage: "arrow.counterclockwise") {
                        library.send(.showEdit(photo.id, nil))
                    }
                }
            }
            .tint(Self.actionTint)
            Button("Details", systemImage: "info.circle") { showsDetails.toggle() }
            .tint(Self.actionTint)
            .keyboardShortcut("i")
        }
    }

    private func title(_ photo: Photo) -> String {
        photo.taken.map(Words.day) ?? photo.name
    }

    /// At the bottom only on iPhone: in a wide window, the bar there would
    /// reach into the details, where nobody sees its white buttons.
    @ToolbarContentBuilder private func bar(@ViewBuilder _ buttons: () -> some View) -> some ToolbarContent {
        #if os(iOS)
            if width == .compact {
                // The system's own glass there stays light, whatever the
                // toolbar's color scheme is, and would be gray on black.
                ToolbarItem(placement: .bottomBar) {
                    HStack(spacing: 8) { buttons() }
                        .buttonStyle(DarkBarButtonStyle())
                        .padding(.horizontal, 10)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .environment(\.colorScheme, .dark)
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItemGroup(placement: .primaryAction) { buttons().tint(Self.actionTint) }
            }
        #else
            ToolbarItemGroup(placement: .primaryAction) { buttons().tint(Self.actionTint) }
        #endif
    }

    #if os(macOS)
        private static let actionTint = Design.accentText
        private static let detailsAtStart = true
    #else
        private static let actionTint = Color.white
        private static var detailsAtStart: Bool { Launch.showsDetails }
    #endif
}

/// Keeps the open photo on the screen when the pager gets other photos or another
/// width. By itself, it can end up at a photo nearby, below the title and the
/// buttons of the open one. A photo that just opened is in its place. The pager
/// would keep a scroll to it for later, and jump back in the middle of a swipe.
private struct StaysOnPhoto: ViewModifier {
    let photo: EntityID?
    let nearby: NearbyPhotos

    func body(content: Content) -> some View {
        ScrollViewReader { scroll in
            content
                .onChange(of: nearby) { before, _ in
                    guard before.isPlaced, let photo else { return }
                    scroll.scrollTo(photo, anchor: .center)
                    // Once may be too early.
                    Task { scroll.scrollTo(photo, anchor: .center) }
                }
                #if os(iOS)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: { before, width in
                        guard before > 0, width != before, let photo else { return }
                        // Before the photos have their new width, it would miss.
                        Task { scroll.scrollTo(photo, anchor: .center) }
                    }
                #endif
        }
    }
}

#if os(iOS)
    /// A white symbol, with as much room around it as the system's bars give.
    private struct DarkBarButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .labelStyle(.iconOnly)
                .imageScale(.large)
                .foregroundStyle(.white)
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
                .frame(width: 44, height: 48)
                .contentShape(.rect)
        }
    }
#endif

#if os(macOS)
    /// Stops at one photo. When the photo's place is first set, the system's
    /// paging counts the width of the sidebar twice and moves it aside.
    private struct PageSnapping: ScrollTargetBehavior {
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            // Nothing moves, so it's in its place already.
            guard target.rect != context.originalTarget.rect else { return }
            PagingScrollTargetBehavior().updateTarget(&target, context: context)
        }
    }
#endif

/// Leads from a photo to the question about it.
private struct ReviewCapsule: View {
    @Environment(LibraryModel.self) private var library
    let review: Review

    var body: some View {
        NavigationLink(value: Route.review(review.id)) {
            Label(text, systemImage: "square.on.square")
        }
        .buttonStyle(MainButtonStyle())
        .padding(16)
    }

    private var text: String {
        if case .edits = review.question { return "Edited on two devices" }
        return review.title(in: library)
    }
}

private struct PhotoPage: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    /// Pages next to the open photo's are there too.
    let isOpen: Bool
    @Binding var isZoomed: Bool
    let isMarking: Bool
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var isFetching = false
    /// The original's pixels, only while the photo is zoomed.
    @State private var sharp: Bitmap?
    @State private var live = LivePlayer()

    private struct Zoomed: Equatable {
        let edit: EditID?
        let isZoomed: Bool
    }

    var body: some View {
        VStack(spacing: 0) {
            picture
            // Below the photo, because a tall one fills the page.
            if let review {
                // The bar for sharing takes its place for as long as it's there.
                ReviewCapsule(review: review).opacity(library.sharing.isSlow ? 0 : 1)
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
            if let file { Task { await library.library.release(file) } }
            file = nil
        }
    }

    private var review: Review? { library.state.reviews.first { $0.photo == photo.id } }

    private var picture: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else if isMarking, photo.canMarkFaces, let frame = photo.frame {
                FaceMarking(photo: photo, frame: frame)
            } else {
                ZoomView(isZoomed: $isZoomed) {
                    ZStack {
                        PictureView(
                            key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
                        if let sharp {
                            Image(decorative: sharp.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        }
                        LiveVideo(live: live)
                    }
                }
                .task(id: Zoomed(edit: photo.shownEdit, isZoomed: isZoomed)) { await sharpen() }
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isImage)
                .modifier(PlaysLive(photo: photo, live: live, isOpen: isOpen, showsBadge: !isZoomed))
                if photo.kind == .video {
                    Button("Play", systemImage: "play.fill", action: play)
                        .labelStyle(.iconOnly)
                        .font(.largeTitle)
                        .buttonStyle(.plain)
                        .padding(24)
                        .glassEffect(in: .circle)
                        .disabled(isFetching)
                        .overlay { if isFetching { ProgressView() } }
                }
            }
        }
    }

    private var label: String {
        let kind = Words.kind(photo)
        let parts = [kind, photo.caption, photo.taken.map(Words.day) ?? photo.name]
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Without a connection, the preview stays.
    private func sharpen() async {
        sharp = nil
        // Not for a short look.
        guard isZoomed, (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        let bitmap = try? await SharpPicture.load(photo, from: library.library)
        if !Task.isCancelled { sharp = bitmap }
    }

    private func play() {
        isFetching = true
        Task {
            do {
                let url = try await library.library.original(of: photo.id)
                file = url
                player = AVPlayer(url: url)
                player?.play()
            } catch {
                library.failure = error.localizedDescription
            }
            isFetching = false
        }
    }
}
