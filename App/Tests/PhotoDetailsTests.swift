import CoreGraphics
import GalleryModel
import Testing

@testable import LocalGallery

@Test func aFlowGoesOnInTheNextRow() {
    let sizes = [CGSize(width: 40, height: 20), CGSize(width: 50, height: 30), CGSize(width: 40, height: 20)]
    let places = Flow.places(sizes, in: 100, spacing: 6)
    #expect(places.map(\.origin) == [.zero, CGPoint(x: 46, y: 0), CGPoint(x: 0, y: 36)])
    // One that's too wide has a row of its own, without an empty one before it.
    #expect(Flow.places([CGSize(width: 200, height: 20)], in: 100, spacing: 6).map(\.origin) == [.zero])
}

@MainActor @Test func aYesConfirmsEveryGuessOfAPerson() async throws {
    let library = try await openSample()
    var photo = try #require(library.index.photos["photo:p2"])
    let area = FaceArea(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
    photo.faces = [
        Face(id: "a", area: area, person: "person:tom", isGuess: true),
        Face(id: "b", area: area, person: "person:tom"),
        Face(id: "c", area: area, person: "person:jonas-2", isGuess: true),
        Face(id: "d", area: area),
    ]
    #expect(photo.guesses(of: "person:tom") == [FaceRef(photo: "photo:p2", face: "a")])
    #expect(photo.guesses(of: "person:lena").isEmpty)
    #expect(photo.unnamedFaces == 1)
}
