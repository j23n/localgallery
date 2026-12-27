import AVFoundation
import GalleryModel
import SwiftUI

/// Plays a Live Photo's video over the photo, in the same place: press and hold
/// on iPhone and iPad, force click on a Mac, or click its badge.
struct PlaysLive: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Environment(\.scenePhase) private var scene
    @AppStorage("mutesLivePhotos") private var isMuted = false
    let photo: Photo
    let live: LivePlayer
    let isOpen: Bool
    let showsBadge: Bool
    @State private var presses = 0

    func body(content: Content) -> some View {
        content
            .gesture(PressToPlay(isEnabled: isOpen && photo.playsLive, start: press, stop: live.stop))
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .overlay(alignment: .topLeading) {
                if photo.playsLive, showsBadge {
                    LiveBadge(phase: live.phase, isMuted: $isMuted) { live.phase == .still ? play() : live.stop() }
                }
            }
            .onChange(of: isMuted) { live.mute(isMuted) }
            .onChange(of: isOpen) { if !isOpen { live.stop() } }
            // Another version has another video, or none.
            .onChange(of: photo.shownEdit) { live.close() }
            .onChange(of: scene) { if scene == .background { live.stop() } }
            .onAppear { if isOpen, Launch.plays { play() } }
            .onDisappear { live.close() }
    }

    private func press() {
        presses += 1
        play()
    }

    private func play() {
        live.play(photo, from: library.library, isMuted: isMuted) { library.failure = $0 }
    }
}

/// Says that the photo is live, plays it once, and turns its sound on and off.
private struct LiveBadge: View {
    let phase: LivePlayer.Phase
    @Binding var isMuted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                HStack(spacing: 5) {
                    // The symbol keeps its place while the video is on its way.
                    Image(systemName: "livephoto")
                        .opacity(phase == .fetching ? 0 : 1)
                        .overlay { if phase == .fetching { ProgressView().controlSize(.mini).tint(.white) } }
                    Text("LIVE")
                }
                .modifier(Pill())
                .foregroundStyle(phase == .playing ? Design.accent : .white)
            }
            .accessibilityLabel(phase == .still ? "Play Live Photo" : "Stop Live Photo")
            .help(phase == .still ? "Play Live Photo" : "Stop Live Photo")
            Button { isMuted.toggle() } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 18)
                    .modifier(Pill())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel(isMuted ? "Turn On Sound" : "Turn Off Sound")
            .help(isMuted ? "Turn On Sound" : "Turn Off Sound")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, Self.margin)
    }

    private struct Pill: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(.black.opacity(0.45), in: .capsule)
                // Easier to hit than it looks.
                .frame(minHeight: LiveBadge.height)
                .contentShape(.rect)
        }
    }

    #if os(macOS)
        private static let height: CGFloat = 26
        private static let margin: CGFloat = 12
    #else
        private static let height: CGFloat = 44
        private static let margin: CGFloat = 0
    #endif
}

/// The video's picture. It covers the photo while it plays.
struct LiveVideo: View {
    let live: LivePlayer

    var body: some View {
        let isShown = live.phase == .playing && live.hasFrame
        ZStack {
            if let player = live.player {
                // Where the video has another shape than the photo, the photo
                // would show next to it.
                Design.dark
                PlayerLayer(player: player) { live.hasFrame = $0 }
            }
        }
        // Together, or the dark would show through while they fade.
        .compositingGroup()
        .opacity(isShown ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
    private struct PlayerLayer: UIViewRepresentable {
        let player: AVPlayer
        let hasFrame: (Bool) -> Void

        func makeUIView(context: Context) -> LayerView { LayerView(hasFrame: hasFrame) }
        func updateUIView(_ view: LayerView, context: Context) { view.show(player) }

        final class LayerView: UIView {
            private let video = AVPlayerLayer()
            private var frames: FrameWatch?

            init(hasFrame: @escaping (Bool) -> Void) {
                super.init(frame: .zero)
                layer.addSublayer(video)
                frames = FrameWatch(video, hasFrame)
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            func show(_ player: AVPlayer) { if video.player !== player { video.player = player } }

            override func layoutSubviews() {
                super.layoutSubviews()
                video.place(in: bounds)
            }
        }
    }

    private struct PressToPlay: UIGestureRecognizerRepresentable {
        let isEnabled: Bool
        let start: () -> Void
        let stop: () -> Void

        func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
            let press = UILongPressGestureRecognizer()
            press.minimumPressDuration = 0.25
            return press
        }

        func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) {
            press.isEnabled = isEnabled
        }

        func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
            switch press.state {
            case .began: start()
            case .ended, .cancelled, .failed: stop()
            default: break
            }
        }
    }
#else
    private struct PlayerLayer: NSViewRepresentable {
        let player: AVPlayer
        let hasFrame: (Bool) -> Void

        func makeNSView(context: Context) -> LayerView { LayerView(hasFrame: hasFrame) }
        func updateNSView(_ view: LayerView, context: Context) { view.show(player) }

        final class LayerView: NSView {
            private let video = AVPlayerLayer()
            private var frames: FrameWatch?

            init(hasFrame: @escaping (Bool) -> Void) {
                super.init(frame: .zero)
                wantsLayer = true
                layer?.addSublayer(video)
                frames = FrameWatch(video, hasFrame)
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            func show(_ player: AVPlayer) { if video.player !== player { video.player = player } }

            override func layout() {
                super.layout()
                video.place(in: bounds)
            }
        }
    }

    private struct PressToPlay: NSGestureRecognizerRepresentable {
        let isEnabled: Bool
        let start: () -> Void
        let stop: () -> Void

        func makeNSGestureRecognizer(context: Context) -> ForceClickRecognizer { ForceClickRecognizer() }

        func updateNSGestureRecognizer(_ click: ForceClickRecognizer, context: Context) {
            click.isEnabled = isEnabled
        }

        func handleNSGestureRecognizerAction(_ click: ForceClickRecognizer, context: Context) {
            switch click.state {
            case .began: start()
            case .ended, .cancelled, .failed: stop()
            default: break
            }
        }
    }

    /// Begins with a force click on a Force Touch trackpad, and ends when the
    /// finger lets go. Easing off a little doesn't end it.
    final class ForceClickRecognizer: NSGestureRecognizer {
        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepClick)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        /// Without its own, AppKit doesn't send it the pressure or the mouse up.
        override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }

        override func pressureChange(with event: NSEvent) {
            // The second stage is the force click. The first is any click.
            if event.stage >= 2, state == .possible { state = .began }
        }

        override func mouseUp(with event: NSEvent) {
            state = state == .possible ? .failed : .ended
        }
    }
#endif

extension AVPlayerLayer {
    /// Without the animation that layers have by themselves.
    fileprivate func place(in bounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds
        CATransaction.commit()
    }
}

/// Says whether a layer has a frame of the video to show.
@MainActor private final class FrameWatch {
    private var observation: NSKeyValueObservation?

    init(_ layer: AVPlayerLayer, _ hasFrame: @escaping (Bool) -> Void) {
        let report = { @MainActor (isReady: Bool) in hasFrame(isReady) }
        observation = layer.observe(\.isReadyForDisplay, options: [.new]) { _, change in
            guard let isReady = change.newValue else { return }
            Task { await report(isReady) }
        }
    }
}
