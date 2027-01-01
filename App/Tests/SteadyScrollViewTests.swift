#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import LocalGallery

    @MainActor @Observable private final class Content {
        var height: CGFloat = 100
        @ObservationIgnored var width: CGFloat = 0
    }

    /// In the same navigation as in the app.
    private struct Stage: View {
        let content: Content

        var body: some View {
            NavigationSplitView(columnVisibility: .constant(.detailOnly)) {
                Text("Sidebar")
            } detail: {
                NavigationStack {
                    SteadyScrollView {
                        Color.clear
                            .frame(height: content.height)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { content.width = $0 }
                    }
                }
            }
        }
    }

    /// The content follows the window down as well as up, and has the same width
    /// with and without a scroll bar. Only a Mac with a mouse has one that takes room.
    @MainActor @Test func contentKeepsItsWidthBesideTheBar() async throws {
        let content = Content()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Stage(content: content))
        window.orderFront(nil)
        defer { window.close() }

        for width: CGFloat in [800, 1000, 700, 900, 600] {
            window.setContentSize(NSSize(width: width, height: 400))
            for height: CGFloat in [100, 2000] {
                content.height = height
                func expected() -> CGFloat {
                    let style = NSScroller.preferredScrollerStyle
                    return style == .legacy
                        ? width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: style) : width
                }
                let end = Date.now.addingTimeInterval(5)
                repeat { try await Task.sleep(for: .milliseconds(100)) } while content.width != expected()
                    && Date.now < end
                #expect(content.width == expected(), "\(Int(width)) wide, content \(Int(height)) high")
            }
        }
    }
#endif
