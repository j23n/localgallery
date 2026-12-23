import FaceCore
import Testing

private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

@Test func aSimilarityBringsPointsBack() throws {
    let turn = Similarity(a: 0.5, b: 1.2, dx: 10, dy: -4)
    let points = [Point(0, 0), Point(10, 3), Point(-2, 7), Point(5, 5)]
    let found = try #require(Similarity(from: points, to: points.map { turn($0) }))
    #expect(near(found.a, 0.5) && near(found.b, 1.2) && near(found.dx, 10) && near(found.dy, -4))
    let back = found.inverse(found(Point(3, 8)))
    #expect(near(back.x, 3) && near(back.y, 8))
    #expect(Similarity(from: [Point(1, 1), Point(1, 1)], to: [Point(0, 0), Point(1, 1)]) == nil)
}

@Test func drawingMovesPixels() {
    var picture = Pixels(width: 4, height: 4, bytes: Array(repeating: 0, count: 48))
    picture.bytes[(1 * 4 + 2) * 3] = 200
    let moved = picture.drawn(Similarity(a: 1, b: 0, dx: 1, dy: 2), width: 5, height: 5)
    #expect(moved.bytes[(3 * 5 + 3) * 3] == 200)
    #expect(moved.bytes.filter { $0 > 0 }.count == 1)
}

@Test func overlappingFacesCountOnce() {
    // A picture of 32 by 32 has 16 squares of 8 pixels.
    var level = YuNet.Level(stride: 8, classes: .init(repeating: 0, count: 16), objects: .init(repeating: 0, count: 16),
                            boxes: .init(repeating: 0, count: 64), points: .init(repeating: 0, count: 160))
    for (index, sure) in [(5, Float(0.9)), (6, 1)] {
        level.classes[index] = sure
        level.objects[index] = sure
        // Both say that the middle is at 16, 8, and the face twice as large as a square.
        level.boxes[index * 4] = index == 5 ? 1 : 0
        level.boxes[index * 4 + 2] = 0.6931472
        level.boxes[index * 4 + 3] = 0.6931472
    }
    let faces = YuNet.faces([level], side: 32, confidence: 0.5)
    #expect(faces.count == 1)
    #expect(faces.first.map { near($0.confidence, 1) && abs($0.x - 8) < 0.001 && abs($0.y) < 0.001 && abs($0.width - 16) < 0.001 } == true)
}

@Test func peopleComeApart() {
    var random = SystemRandomNumberGenerator()
    // Three people, each in a direction of their own, with some noise.
    let faces = (0..<60).map { index in
        unit((0..<32).map { $0 == index % 3 ? 1 : Float.random(in: -0.08...0.08, using: &random) })
    }
    let groups = Similarities(faces, least: 0.3).groups(likeness: 0.5)
    #expect(groups.map(\.count) == [20, 20, 20])
    #expect(groups.allSatisfy { group in Set(group.map { $0 % 3 }).count == 1 })
    #expect(Similarities([], least: 0.3).groups(likeness: 0.5).isEmpty)
    #expect(Similarities([[1, 0], [0, 1]], least: 0.3).groups(likeness: 0.5).count == 2)
}
