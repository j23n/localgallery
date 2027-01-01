import SwiftUI

/// A scroll view for content that gets lower when it gets narrower, such as a
/// grid whose cells grow with the window.
///
/// With a mouse, the Mac's scroll bar takes room. It narrows such content, and if
/// that then fits, the bar goes, the content grows, and it comes back, until the
/// app crashes. So its room always stays free.
struct SteadyScrollView<Content: View>: View {
    @ViewBuilder var content: Content

    #if os(macOS)
        /// Together with the scroll bar.
        @State private var width: CGFloat?
        @State private var bar = NSScroller.preferredScrollerStyle

        var body: some View {
            ScrollView {
                content
                    .frame(width: widthBesideBar)
                    // Without the minimum of 0, the page could only get wider.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // Also shortly after the start, when the system has found the mouse.
            .onReceive(
                NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)
            ) { _ in bar = NSScroller.preferredScrollerStyle }
        }

        private var widthBesideBar: CGFloat? {
            guard let width, bar == .legacy else { return nil }
            return max(0, width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: bar))
        }
    #else
        var body: some View { ScrollView { content } }
    #endif
}
