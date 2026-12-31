#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import LocalGallery

    @MainActor @Observable private final class Presses {
        var isOn = true
        var count = 0
    }

    private struct Screen: View {
        let presses: Presses

        var body: some View {
            Color.clear.frame(width: 200, height: 200).onEscape(presses.isOn) { presses.count += 1 }
        }
    }

    /// Presses Esc in the window, and gives SwiftUI time before and after.
    @MainActor private func pressEscape(in window: NSWindow) async throws {
        try await Task.sleep(for: .milliseconds(200))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(50))
    }

    @MainActor @Test func escapeWorksWithoutTheFocusAndOnlyWhileItsOn() async throws {
        let presses = Presses()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Screen(presses: presses))
        window.orderFront(nil)
        defer { window.close() }

        try await pressEscape(in: window)
        #expect(presses.count == 1)
        presses.isOn = false
        try await pressEscape(in: window)
        #expect(presses.count == 1)
    }
#endif
