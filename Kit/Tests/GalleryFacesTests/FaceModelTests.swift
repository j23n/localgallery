@testable import GalleryFaces
import Foundation
import GalleryLibrary
import GalleryModel
@testable import GallerySample
import Testing

private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

@Suite struct PixelTests {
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
}

#if canImport(CoreML)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// With one of the drawn people, whom the models take for a real one.
@Suite(.serialized) struct FaceModelTests {
    /// What OpenCV says about the picture, with the same models in ONNX.
    private let place = FaceArea(x: 0.326, y: 0.306, width: 0.342, height: 0.379)
    private let print = """
        ys0Q2nxX9oH1EygzLuQHKhIIoze+4OHB9z/bCiC1IAAD8gu8z/nlFCcSNvci7QLv/MYUiPgt5yD+zrckBgbz6wWT6i4sEhkaABgbCML8pQgk1+8q1A4Q3bzOC+EL\
        C/fhC0bM+RkIUNPiKiho7/QvwjbtAdLSIQ78Bzj7JtqHKRU=
        """

    private func picture() throws -> Data { try SampleContent.picture(named: "p4") }

    private func likeness(_ a: [Float], _ b: [Float]) -> Float {
        func length(_ all: [Float]) -> Float { all.reduce(0) { $0 + $1 * $1 }.squareRoot() }
        return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } / length(a) / length(b)
    }

    @Test func theModelsSayWhatOpenCVSays() async throws {
        let faces = try await ModelFaceFinder().faces(in: picture())
        #expect(faces.count == 1)
        let face = try #require(faces.first)
        #expect(face.area.overlap(with: place) > 0.9)
        let found = try #require(face.print), expected = try #require(Data(base64Encoded: print)).map { Float(Int8(bitPattern: $0)) }
        #expect(found.count == 128)
        #expect(likeness(found, expected) > 0.95)
    }

    @Test(arguments: [8.0, -8]) func aTiltedHeadStaysTheSamePerson(degrees: Double) async throws {
        let finder = ModelFaceFinder(), level = try picture()
        let source = try #require(CGImageSourceCreateWithData(level as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try #require(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.translateBy(x: 200, y: 200)
        context.rotate(by: degrees * .pi / 180)
        context.draw(image, in: CGRect(x: -200, y: -200, width: 400, height: 400))
        let data = NSMutableData(), tilted = try #require(context.makeImage())
        let file = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, tilted, nil)
        #expect(CGImageDestinationFinalize(file))
        let one = try #require(await finder.faces(in: level).first?.print), other = try #require(await finder.faces(in: data as Data).first?.print)
        #expect(likeness(one, other) > 0.6)
    }

    @Test func aPictureWithoutPeopleHasNoFaces() async throws {
        #expect(try await ModelFaceFinder().faces(in: SampleContent.picture(named: "lake")).isEmpty)
    }

    @Test func aBrokenPictureIsAnError() async {
        await #expect(throws: (any Error).self) { try await ModelFaceFinder().faces(in: Data("no picture".utf8)) }
    }
}
#endif
