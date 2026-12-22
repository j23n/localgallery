import SwiftUI

/// Pinch or double-tap to zoom, and drag to look around.
struct ZoomView<Content: View>: View {
    @Binding var isZoomed: Bool
    @ViewBuilder var content: Content

    @State private var scale = 1.0
    @State private var offset = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { space in
            content
                .frame(width: space.size.width, height: space.size.height)
                .scaleEffect(scale * pinch)
                .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                .contentShape(.rect)
                .onTapGesture(count: 2) { withAnimation(.snappy) { zoom(to: scale > 1 ? 1 : 2.5, in: space.size) } }
                .gesture(
                    DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            offset.width += value.translation.width
                            offset.height += value.translation.height
                            withAnimation(.snappy) { zoom(to: scale, in: space.size) }
                        },
                    isEnabled: scale > 1
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            let scale = scale * value.magnification
                            withAnimation(.snappy) { zoom(to: scale, in: space.size) }
                        }
                )
        }
        .clipped()
    }

    /// Keeps the picture from leaving the screen.
    private func zoom(to wanted: Double, in size: CGSize) {
        scale = min(6, max(1, wanted))
        let edge = CGSize(width: size.width * (scale - 1) / 2, height: size.height * (scale - 1) / 2)
        offset.width = min(edge.width, max(-edge.width, offset.width))
        offset.height = min(edge.height, max(-edge.height, offset.height))
        isZoomed = scale > 1
    }
}
