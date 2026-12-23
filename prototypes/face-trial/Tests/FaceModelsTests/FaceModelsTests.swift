#if canImport(CoreML)
    import CoreGraphics
    import FaceCore
    import FaceModels
    import Foundation
    import Testing

    /// Where `run.sh` puts the models.
    private let models = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../models").standardizedFileURL
    private let isReady = FileManager.default.fileExists(atPath: models.appending(path: "sface.mlpackage").path)
    private let hasAuraFace = FileManager.default.fileExists(atPath: models.appending(path: "auraface.mlpackage").path)

    /// What OpenCV says about the drawn person, with the same two models in ONNX.
    private let place = FoundFace(x: 130.4, y: 122.3, width: 136.7, height: 151.7, confidence: 0.84, points: [])
    private let fingerprint = """
        ys0Q2nxX9oH1EygzLuQHKhIIoze+4OHB9z/bCiC1IAAD8gu8z/nlFCcSNvci7QLv/MYUiPgt5yD+zrckBgbz6wWT6i4sEhkaABgbCML8pQgk1+8q1A4Q3bzOC+EL\
        C/fhC0bM+RkIUNPiKiho7/QvwjbtAdLSIQ78Bzj7JtqHKRU=
        """

    private func portrait(turned degrees: Double = 0) throws -> Photo {
        let file = try #require(Bundle.module.url(forResource: "drawn", withExtension: "jpg", subdirectory: "Files"))
        let photo = try #require(Photo(file))
        guard degrees != 0 else { return photo }
        let context = try #require(
            CGContext(
                data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.translateBy(x: 200, y: 200)
        context.rotate(by: degrees * .pi / 180)
        context.draw(photo.image, in: CGRect(x: -200, y: -200, width: 400, height: 400))
        return try #require(context.makeImage().flatMap { Photo($0) })
    }

    private func likeness(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    @Suite(.enabled(if: isReady, "Run run.sh first."), .serialized) struct FaceModelsTests {
        private func print(of face: FoundFace, in photo: Photo, _ kind: Recognizer.Kind = .sface) async throws -> [Float] {
            let recognizer = try #require(try await Recognizer(kind, models: models))
            return try recognizer.fingerprint(#require(face.straight(in: photo.pixels)))
        }

        @Test func coreMLSaysWhatOpenCVSays() async throws {
            let photo = try portrait(), faces = try await YuNetFinder(models: models).faces(in: photo.pixels)
            #expect(faces.count == 1)
            let face = try #require(faces.first)
            #expect(face.overlap(place) > 0.9)
            let expected = unit(try #require(Data(base64Encoded: fingerprint)).map { Float(Int8(bitPattern: $0)) })
            let found = try await print(of: face, in: photo)
            #expect(found.count == 128)
            #expect(likeness(found, expected) > 0.95)
        }

        @Test(arguments: [8.0, -8]) func aTiltedHeadStaysTheSamePerson(degrees: Double) async throws {
            let level = try portrait(), tilted = try portrait(turned: degrees), finder = try await YuNetFinder(models: models)
            let one = try await print(of: #require(finder.faces(in: level.pixels).first), in: level)
            let other = try await print(of: #require(finder.faces(in: tilted.pixels).first), in: tilted)
            #expect(likeness(one, other) > 0.6)
        }

        @Test(.enabled(if: hasAuraFace)) func auraFaceKnowsAPersonAgain() async throws {
            let level = try portrait(), tilted = try portrait(turned: 8), finder = try await YuNetFinder(models: models)
            let one = try await print(of: #require(finder.faces(in: level.pixels).first), in: level, .auraface)
            let other = try await print(of: #require(finder.faces(in: tilted.pixels).first), in: tilted, .auraface)
            #expect(one.count == 512)
            #expect(likeness(one, other) > 0.5)
        }
    }
#endif
