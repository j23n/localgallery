import Foundation
import GalleryModel
import Testing

private func same(_ a: FaceArea?, _ b: FaceArea) -> Bool {
    guard let a else { return false }
    return abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.width - b.width) < 1e-9 && abs(a.height - b.height) < 1e-9
}

/// In the upper left of a picture that's twice as wide as high.
private let face = FaceArea(x: 0.1, y: 0.2, width: 0.1, height: 0.2)

@Test func theOriginalShowsAFaceWhereItIs() {
    let frame = PictureFrame(width: 2000, height: 1000)
    #expect(frame.aspect == 2)
    #expect(same(frame.shown(face), face))
}

@Test func aTurnMovesAFace() {
    let right = PictureFrame(width: 2000, height: 1000, steps: EditSteps(angle: .init(turns: 1)))
    #expect(right.aspect == 0.5)
    #expect(same(right.shown(face), FaceArea(x: 0.6, y: 0.1, width: 0.2, height: 0.1)))
    let left = PictureFrame(width: 2000, height: 1000, steps: EditSteps(angle: .init(turns: 3)))
    #expect(same(left.shown(face), FaceArea(x: 0.2, y: 0.8, width: 0.2, height: 0.1)))
    let over = PictureFrame(width: 2000, height: 1000, steps: EditSteps(angle: .init(turns: 2)))
    #expect(same(over.shown(face), FaceArea(x: 0.8, y: 0.6, width: 0.1, height: 0.2)))
}

@Test func aCropEnlargesAFaceOrCutsItOff() {
    let near = PictureFrame(width: 2000, height: 1000, steps: EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 0.5)))
    #expect(near.aspect == 2)
    #expect(same(near.shown(face), FaceArea(x: 0.2, y: 0.4, width: 0.2, height: 0.4)))
    let far = PictureFrame(width: 2000, height: 1000, steps: EditSteps(crop: .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5)))
    #expect(far.shown(face) == nil)
}

/// Clockwise, what's left of the middle goes up.
@Test func straighteningTurnsClockwise() throws {
    let frame = PictureFrame(width: 1000, height: 1000, steps: EditSteps(angle: .init(degrees: 10)))
    let shown = try #require(frame.shown(FaceArea(x: 0.15, y: 0.45, width: 0.1, height: 0.1)))
    #expect(shown.midY < 0.5 && shown.midX < 0.5)
    #expect(shown.width > 0.1)
}

@Test(arguments: 0..<4) func aPlaceInAVersionLeadsBackToTheOriginal(turns: Int) throws {
    let steps = EditSteps(angle: .init(turns: turns, degrees: -7), crop: .init(x: 0.05, y: 0.02, width: 0.9, height: 0.95))
    let frame = PictureFrame(width: 3000, height: 2000, steps: steps)
    let area = FaceArea(x: 0.35, y: 0.4, width: 0.1, height: 0.2)
    #expect(same(frame.original(try #require(frame.shown(area))), area))
}

@Test func aFinishedPictureHasNoFrame() {
    let author = Author(device: "Mac", deviceKind: .mac, date: .now)
    var photo = Photo(id: "photo:1", name: "a.jpg", width: 300, height: 200, added: .now,
                      edits: [PhotoEdit(id: "a", steps: nil, author: author), PhotoEdit(id: "b", steps: EditSteps(mono: .init()), base: "a", author: author),
                              PhotoEdit(id: "c", steps: EditSteps(angle: .init(turns: 1)), author: author)])
    #expect(photo.frame?.aspect == 1.5)
    photo.shownEdit = "a"
    #expect(photo.frame == nil)
    photo.shownEdit = "b"
    #expect(photo.frame == nil)
    photo.shownEdit = "c"
    #expect(photo.frame?.aspect == 200.0 / 300)
}

@Test func aPortraitIsASquareInThePicture() {
    let portrait = face.portrait(aspect: 2)
    #expect(abs(portrait.width * 2 - portrait.height) < 1e-9)
    #expect(abs(portrait.midX - face.midX) < 1e-9)
    let corner = FaceArea(x: 0, y: 0, width: 0.1, height: 0.2).portrait(aspect: 2)
    #expect(corner.x == 0 && corner.y == 0)
    // A face as large as the picture gets all that a square can have.
    #expect(FaceArea(x: 0, y: 0, width: 0.5, height: 1).portrait(aspect: 2).height == 1)
    // The lower third is free for a text.
    let small = FaceArea(x: 0.4, y: 0.4, width: 0.05, height: 0.1), tile = small.portrait(aspect: 2, hasText: true)
    #expect(small.y > tile.y && small.y + small.height < tile.y + tile.height * 0.64)
}

@Test func areasOverlap() {
    #expect(face.overlap(with: face) > 0.999)
    #expect(face.overlap(with: FaceArea(x: 0.5, y: 0.5, width: 0.1, height: 0.1)) == 0)
    #expect(abs(face.overlap(with: FaceArea(x: 0.1, y: 0.2, width: 0.1, height: 0.1)) - 0.5) < 1e-9)
    #expect(FaceArea(x: -0.1, y: 0.9, width: 0.3, height: 0.3).inside.map { same($0, FaceArea(x: 0, y: 0.9, width: 0.2, height: 0.1)) } == true)
    #expect(FaceArea(x: 1.1, y: 0, width: 0.3, height: 0.3).inside == nil)
}
