import CoreGraphics
import Foundation
import GalleryMemories
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

@MainActor @Test func aHiddenMemoryGoesAndComesBack() async throws {
    let library = LibraryModel(
        SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
    let following = Task { await library.follow() }
    defer { following.cancel() }
    func wait(until isTrue: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(20)
        while !isTrue(), Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isTrue())
    }

    try await wait { library.memories.isLoaded }
    let trip = try #require(library.memories["days/2026-10-09"])
    #expect(trip.title == "Eibsee")
    #expect(library.photos(in: .memory(trip.id)).count == trip.photos.count)

    #expect(await library.perform(library.memories.hide(trip)))
    try await wait { library.memories.hidden.map(\.id) == [trip.id] }
    #expect(library.memories[trip.id] == nil)

    #expect(await library.perform(library.memories.showAgain(trip)))
    try await wait { library.memories[trip.id] != nil }
    #expect(library.memories.hidden.isEmpty)
}

@MainActor @Test func collectionsIsFilledInWhenTheLibraryShows() async {
    let library = LibraryModel(
        SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
    await library.prepare()
    #expect(library.isLoaded && !library.index.grid.isEmpty && !library.visiblePeople.isEmpty)
    #expect(!library.memories.today.isEmpty && library.places.count > 0 && !library.places.found.towns.isEmpty)
}

@Test func aSlideshowKeepsItsTime() {
    let start = Date(timeIntervalSince1970: 0)
    func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    var slides = Slides(count: 4)
    // Loading the picture takes none of its time.
    #expect(slides.left(at(9)) == Slides.duration)
    slides.begin(at(10))
    #expect(slides.elapsed(at(12)) == 2)

    slides.pause(at(12))
    slides.begin(at(13))
    #expect(slides.elapsed(at(60)) == 2)
    slides.resume()
    slides.begin(at(100))
    #expect(slides.elapsed(at(101)) == 3 && slides.progress(at(101)) == 0.15)
}

@Test func aSlideshowStartsOver() {
    var slides = Slides(count: 3)
    slides.go(-1)
    #expect(slides.index == 2 && slides.shown.map(\.index) == [0, 2] && slides.next == 0)
    slides.go(1)
    #expect(slides.index == 0 && slides.shown.map(\.index) == [2, 0])
    var empty = Slides(count: 0)
    empty.go(1)
    #expect(empty.index == 0 && empty.shown.isEmpty && empty.progress(.now) == 0)
}

@Test func aSlideStaysTheSameUnderTheNextOne() {
    // With two photos, each one also comes back right away.
    for count in 1...4 {
        var slides = Slides(count: count)
        for step in [1, 1, -1, 1, -1, -1] {
            let before = slides.shown
            slides.go(step)
            #expect(slides.shown.count == 2 && slides.shown.first == before.last)
            // The new one is on top, and it isn't a view that's still leaving.
            #expect(slides.shown[1].id > slides.shown[0].id && !before.contains { $0.id == slides.shown[1].id })
        }
    }
}

@Test func aSwipeOnASlideshowIsNoTap() {
    func touch(at x: CGFloat, by width: CGFloat = 0, _ height: CGFloat = 0) -> SlideTouch? {
        SlideTouch(from: CGPoint(x: x, y: 400), by: CGSize(width: width, height: height), width: 900)
    }
    #expect(touch(at: 100) == .back && touch(at: 800) == .forward)
    #expect(touch(at: 800, by: 4, -3) == .forward)
    // Where it starts doesn't matter for a swipe.
    #expect(touch(at: 800, by: 200, 30) == .back && touch(at: 100, by: 200, 30) == .back)
    #expect(touch(at: 800, by: -200, 30) == .forward && touch(at: 100, by: -200, 30) == .forward)
    #expect(touch(at: 800, by: 20, 200) == .close)
    #expect(touch(at: 800, by: 0, -200) == nil && touch(at: 800, by: 20) == nil && touch(at: 800, by: 0, 30) == nil)
}
