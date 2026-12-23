import Foundation
import GalleryMemories
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

@MainActor @Test func aHiddenMemoryGoesAndComesBack() async throws {
    let opened = try await SampleOpener(startsFilled: true, render: Renderer.jpeg).open()
    let library = LibraryModel(try #require(opened))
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
    #expect(slides.index == 2 && slides.previous == 0 && slides.next == 0)
    slides.go(1)
    #expect(slides.index == 0 && slides.previous == 2)
    var empty = Slides(count: 0)
    empty.go(1)
    #expect(empty.index == 0 && empty.progress(.now) == 0)
}
