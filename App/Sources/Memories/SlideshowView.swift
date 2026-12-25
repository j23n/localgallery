import GalleryMemories
import GalleryModel
import SwiftUI

/// Plays the photos of a memory, one after the other.
struct SlideshowView: View {
    static let window = "slideshow"

    @Environment(LibraryModel.self) private var library
    let id: Memory.ID

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let memory = library.memories[id] {
                // It goes on with the photos it began with.
                Player(memory: memory, photos: library.photos(in: .memory(id))).id(id)
            }
        }
        .preferredColorScheme(.dark)
        #if os(iOS)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
        #endif
    }
}

private struct Player: View {
    /// A change of these starts the time for the photo.
    private struct Step: Equatable {
        var turn: Slides.Turn?
        var isPaused: Bool
    }

    /// How long a photo takes to fade in, in seconds.
    private static let fade = 0.55

    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var memory: Memory
    @State private var photos: [Photo]
    @State private var slides: Slides
    @State private var awake = AwakeScreen()
    /// Without the focus, the keys wouldn't reach it.
    @FocusState private var isFocused: Bool

    init(memory: Memory, photos: [Photo]) {
        _memory = State(initialValue: memory)
        _photos = State(initialValue: photos)
        _slides = State(initialValue: Slides(count: photos.count))
    }

    var body: some View {
        ZStack {
            pictures.ignoresSafeArea()
            touches.ignoresSafeArea()
            VStack(spacing: 0) {
                top
                spokenSides
                bottom
            }
        }
        .foregroundStyle(.white)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) { go(-1) }
        .onKeyPress(.rightArrow) { go(1) }
        .onKeyPress(.space) { pauseOrGoOn() }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onAppear {
            isFocused = true
            awake.isOn = true
        }
        .onDisappear { awake.isOn = false }
        .task(id: Step(turn: slides.shown.last, isPaused: slides.isPaused)) { await play() }
    }

    private func play() async {
        guard !slides.isPaused, photos.indices.contains(slides.index) else { return }
        // A picture may have to be downloaded first. One that can't be shown
        // has its time too, or a missing photo would stop everything.
        _ = try? await library.pictures.bitmap(PictureKey(photos[slides.index], size: .preview))
        guard !Task.isCancelled else { return }
        slides.begin(.now)
        for size in [PictureSize.thumb, .preview] {
            _ = try? await library.pictures.bitmap(PictureKey(photos[slides.next], size: size))
        }
        try? await Task.sleep(for: .seconds(slides.left(.now)))
        guard !Task.isCancelled else { return }
        go(1)
    }

    @discardableResult
    private func go(_ step: Int) -> KeyPress.Result {
        withAnimation(.easeInOut(duration: Self.fade)) { slides.go(step) }
        return .handled
    }

    @discardableResult
    private func pauseOrGoOn() -> KeyPress.Result {
        if slides.isPaused { slides.resume() } else { slides.pause(.now) }
        return .handled
    }

    // MARK: Parts

    private var pictures: some View {
        ZStack {
            // Each photo has a view of its own, which stays under the next one
            // while that fades in. A view that took on another photo would
            // show the old one for a moment.
            ForEach(slides.shown) { turn in
                SlidePicture(photo: photos[turn.index])
                    .accessibilityHidden(turn != slides.shown.last)
                    .zIndex(Double(turn.id))
                    .transition(
                        .asymmetric(
                            insertion: .opacity,
                            // Goes once the photo over it hides it, even when
                            // that one is still fading in.
                            removal: .opacity.animation(.linear(duration: 0.1).delay(Self.fade))))
            }
        }
    }

    private var top: some View {
        HStack {
            #if os(iOS)
                RoundButton(title: "Close", symbol: "xmark") { dismiss() }
            #endif
            Spacer()
        }
        .padding(16)
    }

    /// Takes the touches that no button takes. It's one gesture, so a swipe
    /// can't also count as a tap.
    private var touches: some View {
        GeometryReader { space in
            Color.clear
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0).onEnded { drag in
                        switch SlideTouch(from: drag.startLocation, by: drag.translation, width: space.size.width) {
                        case .back: go(-1)
                        case .forward: go(1)
                        case .close:
                            // Nobody expects it to close a window on the Mac.
                            #if os(iOS)
                                dismiss()
                            #else
                                break
                            #endif
                        case nil: break
                        }
                    }
                )
        }
        .accessibilityHidden(true)
    }

    /// What VoiceOver has in place of taps and swipes. It's only between the
    /// bars, or it would lie over their buttons.
    private var spokenSides: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityRepresentation {
                HStack {
                    Button("Previous Photo") { go(-1) }
                    Button("Next Photo") { go(1) }
                }
            }
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(memory.title).font(.system(.title, design: .serif).weight(.medium)).italic().lineLimit(2)
                    Text(caption).font(.callout).monospacedDigit().lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .allowsHitTesting(false)
                Spacer(minLength: 0)
                RoundButton(
                    title: slides.isPaused ? "Play" : "Pause", symbol: slides.isPaused ? "play.fill" : "pause.fill"
                ) { pauseOrGoOn() }
            }
            TimelineView(.animation(minimumInterval: 0.04, paused: slides.isPaused)) { time in
                GeometryReader { space in
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white).frame(width: space.size.width * slides.progress(time.date))
                }
            }
            .frame(height: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 48)
        .padding(.bottom, 20)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var caption: String {
        let day = photos.indices.contains(slides.index) ? photos[slides.index].taken.map(Words.day) : nil
        return [day, "\(slides.index + 1) of \(slides.count)"].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The whole photo, over a blurred copy that fills the rest.
private struct SlidePicture: View {
    let photo: Photo

    var body: some View {
        ZStack {
            Color.black
            Color.clear
                .overlay { PictureView(key: PictureKey(photo, size: .thumb)) }
                .clipped()
                .blur(radius: 50, opaque: true)
                .overlay(.black.opacity(0.4))
                .accessibilityHidden(true)
            PictureView(key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
        }
        .clipped()
        // Fades as one picture, not each layer by itself.
        .compositingGroup()
        .accessibilityElement()
        .accessibilityLabel(photo.caption.isEmpty ? photo.taken.map(Words.day) ?? photo.name : photo.caption)
        .accessibilityAddTraits(.isImage)
    }
}

private struct RoundButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The frame is in the label, so all of it can be clicked.
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// Keeps the screen on while a slideshow plays.
@MainActor
private final class AwakeScreen {
    #if os(macOS)
        private var activity: (any NSObjectProtocol)?

        var isOn = false {
            didSet {
                if isOn, activity == nil {
                    activity = ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing a slideshow")
                } else if !isOn, let activity {
                    ProcessInfo.processInfo.endActivity(activity)
                    self.activity = nil
                }
            }
        }
    #else
        var isOn = false {
            didSet { UIApplication.shared.isIdleTimerDisabled = isOn }
        }
    #endif
}
