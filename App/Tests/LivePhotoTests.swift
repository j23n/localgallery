import Foundation
import GalleryModel
import Testing

@testable import LocalGallery

#if os(macOS)
    import AppKit
#endif

@MainActor struct LivePhotoTests {
    /// Waits for something that a player does by itself.
    private func wait(_ sentence: Comment, until fits: () -> Bool) async throws {
        for _ in 0..<1000 where !fits() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(fits(), sentence)
    }

    private func snow(_ library: LibraryModel) throws -> Photo { try #require(library.index.photos["photo:snow"]) }

    @Test func aLivePhotoPlaysOnceAndGoesBack() async throws {
        let library = try await openSample(), live = LivePlayer()
        live.play(try snow(library), from: library.library, isMuted: true) { Issue.record("\($0)") }
        #expect(live.phase == .fetching)
        try await wait("It plays") { live.phase == .playing }
        #expect(live.player?.isMuted == true)
        try await wait("It ends by itself") { live.phase == .still }
        // The next time, it's here already.
        live.play(try snow(library), from: library.library, isMuted: false) { Issue.record("\($0)") }
        #expect(live.phase == .playing && live.player?.isMuted == false)
        live.close()
        #expect(live.phase == .still && live.player == nil)
    }

    @Test func lettingGoEarlyKeepsTheVideoForTheNextTime() async throws {
        let library = try await openSample(), live = LivePlayer()
        live.play(try snow(library), from: library.library, isMuted: true) { Issue.record("\($0)") }
        live.stop()
        try await wait("It's fetched") { live.player != nil }
        #expect(live.phase == .still)
        live.close()
    }

    @Test func aPhotoWithoutAVideoDoesNothing() async throws {
        let library = try await openSample(), live = LivePlayer()
        var edited = try snow(library)
        edited.edits = [
            PhotoEdit(id: "mono", steps: EditSteps(mono: .init()), author: Author(device: "Mac", deviceKind: .mac, date: .now))
        ]
        edited.shownEdit = "mono"
        for photo in [edited, try #require(library.index.photos["photo:lake"])] {
            live.play(photo, from: library.library, isMuted: true) { Issue.record("\($0)") }
            #expect(live.phase == .still)
        }
    }

    @Test func aVideoThatCannotBeFetchedSaysWhy() async throws {
        let library = try await openSample(), live = LivePlayer()
        var gone = try #require(library.index.photos["photo:lake"])
        gone.shownEdit = nil
        gone.isLive = true
        var reason: String?
        live.play(gone, from: library.library, isMuted: true) { reason = $0 }
        try await wait("It fails") { reason != nil }
        #expect(live.phase == .still && reason == LibraryError.notFound.localizedDescription)
    }

    #if os(macOS)
        /// A trackpad's report of how hard the finger presses.
        private final class Pressure: NSEvent {
            private let pressed: Int
            private let target: NSWindow
            private let number: Int
            @MainActor init(stage: Int, in window: NSWindow) {
                pressed = stage
                target = window
                number = window.windowNumber
                super.init()
            }
            required init?(coder: NSCoder) { nil }
            override var type: NSEvent.EventType { .pressure }
            override var stage: Int { pressed }
            override var phase: NSEvent.Phase { .changed }
            override var window: NSWindow? { target }
            override var windowNumber: Int { number }
            override var locationInWindow: NSPoint { NSPoint(x: 50, y: 50) }
        }

        /// Takes clicks also while another app is in front.
        private final class Pad: NSView {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        /// In a window, because AppKit decides which events the recognizer gets.
        @Test func onlyAForceClickBegins() throws {
            let area = NSRect(x: 0, y: 0, width: 100, height: 100)
            let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let pad = Pad(frame: area), click = ForceClickRecognizer()
            pad.addGestureRecognizer(click)
            window.contentView = pad
            // It gets no events in a window that isn't on the screen.
            window.orderFrontRegardless()
            defer { window.close() }
            let down = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(down)
            window.sendEvent(Pressure(stage: 1, in: window))
            #expect(click.state == .possible)
            window.sendEvent(Pressure(stage: 2, in: window))
            #expect(click.state == .began)
            // Easing off goes on until the finger lets go.
            window.sendEvent(Pressure(stage: 1, in: window))
            #expect(click.state == .began)
        }
    #endif
}
