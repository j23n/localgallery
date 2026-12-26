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
            init(stage: Int) {
                pressed = stage
                super.init()
            }
            required init?(coder: NSCoder) { nil }
            override var type: NSEvent.EventType { .pressure }
            override var stage: Int { pressed }
        }

        @Test func onlyAForceClickBegins() {
            let click = ForceClickRecognizer()
            click.pressureChange(with: Pressure(stage: 1))
            #expect(click.state == .possible)
            click.pressureChange(with: Pressure(stage: 2))
            #expect(click.state == .began)
            // Easing off goes on until the finger lets go.
            click.pressureChange(with: Pressure(stage: 1))
            #expect(click.state == .began)
        }
    #endif
}
