import SwiftUI

/// Moves a photo with the finger that pulls it up or down, and closes it when
/// the finger lets go far enough away. Sideways swipes stay the pager's. A Mac
/// doesn't have it.
struct PullsToClose: ViewModifier {
    let isEnabled: Bool
    let close: () -> Void
    @State private var move = CGSize.zero

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                // Made smaller, it would show a thin line of the photos next to it.
                .mask {
                    Rectangle()
                        .padding(.horizontal, move == .zero ? 0 : 1)
                        .ignoresSafeArea(edges: Design.darkEdges)
                }
                .scaleEffect(Pull.scale(move))
                .offset(move)
                .gesture(PullGesture(isEnabled: isEnabled) { move = $0 } end: { end($0, in: $1) })
        #else
            content
        #endif
    }

    #if os(iOS)
        private func end(_ pull: Pull?, in window: UIWindow?) {
            guard let pull, pull.closes else {
                withAnimation(.snappy) { move = .zero }
                return
            }
            // The photo fades where it is. The stack would slide it to the side.
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.25
            window?.layer.add(fade, forKey: "closePhoto")
            close()
        }
    #endif
}

/// A finger's way when it lets go of a photo, in points and points per second.
struct Pull: Equatable {
    var move: CGFloat
    var speed: CGFloat

    /// Far enough, or a short flick. Not when the finger is on its way back.
    var closes: Bool {
        let way: CGFloat = move < 0 ? -1 : 1
        let distance = move * way
        let speed = speed * way
        return (distance >= 100 && speed > -100) || (distance >= 20 && speed >= 600)
    }

    static func isUpOrDown(_ velocity: CGPoint) -> Bool { abs(velocity.y) > abs(velocity.x) }

    /// A photo gets a little smaller on its way out.
    static func scale(_ move: CGSize) -> CGFloat { 1 - min(1, abs(move.height) / 400) * 0.2 }
}

extension ScreenPath {
    /// Goes back without the slide to the side.
    func closeWithoutSlide() {
        guard !routes.isEmpty else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { _ = routes.removeLast() }
    }
}

#if os(iOS)
    /// UIKit's, because it can leave a swipe to the pager before it begins.
    private struct PullGesture: UIGestureRecognizerRepresentable {
        let isEnabled: Bool
        let pull: (CGSize) -> Void
        /// Gets nothing when the system took the touch away.
        let end: (Pull?, UIWindow?) -> Void

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer()
            // Two fingers zoom.
            pan.maximumNumberOfTouches = 1
            pan.delegate = context.coordinator
            return pan
        }

        func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
            pan.isEnabled = isEnabled
        }

        func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
            // In the window, because the photo moves.
            let window = pan.view?.window
            let move = pan.translation(in: window)
            switch pan.state {
            case .began, .changed: pull(CGSize(width: move.x, height: move.y))
            case .ended: end(Pull(move: move.y, speed: pan.velocity(in: window).y), window)
            case .cancelled, .failed: end(nil, window)
            default: break
            }
        }

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
                return Pull.isUpOrDown(pan.velocity(in: pan.view?.window))
            }
        }
    }
#endif
