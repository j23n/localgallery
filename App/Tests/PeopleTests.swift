import GalleryModel
import Testing

@testable import LocalGallery

@MainActor @Test func aNameFindsThePeopleItMayMean() async throws {
    let library = try await openSample()
    #expect(library.people(matching: "l").map(\.name) == ["Lena"])
    #expect(library.people(matching: " ADA ").map(\.name) == ["Ada"])
    #expect(library.people(matching: "en").isEmpty)
    #expect(library.people(matching: "Lena", without: ["person:lena"]).isEmpty)
    #expect(library.people(matching: "").count == 7)
}

@MainActor @Test func aShortDragMarksAFaceOfTheUsualSize() throws {
    let click = try #require(
        FaceMarking.finished(FaceArea(x: 0.5, y: 0.5, width: 0.001, height: 0), aspect: 1.5))
    #expect(abs(click.midX - 0.5) < 0.001 && abs(click.midY - 0.5) < 0.001)
    // A square on the screen.
    #expect(abs(click.width * 1.5 - click.height) < 0.001)
    let drag = FaceArea(x: 0.9, y: 0.2, width: 0.2, height: 0.3)
    #expect(FaceMarking.finished(drag, aspect: 1.5) == drag.inside)
}
