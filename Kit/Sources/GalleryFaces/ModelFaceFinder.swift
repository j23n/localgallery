#if canImport(CoreML)
import CoreML
import Foundation
import GalleryLibrary
import GalleryModel
import ImageIO

/// Finds faces with two models that are part of the app: YuNet sees where they
/// are, and SFace what they look like. Nothing leaves the device.
public actor ModelFaceFinder: FaceFinder {
    /// The side of the square picture that YuNet looks at.
    private static let side = 1024

    private var models: (finder: Model, recognizer: Model)?

    public init() {}

    public func faces(in picture: Data) async throws -> [FoundFace] {
        let models = try await loaded()
        guard let picture = Pixels(picture) else { throw CocoaError(.fileReadCorruptFile) }
        return try see(picture, with: models.finder).filter { $0.isLargeEnough(in: picture) }.map { face in
            let area = FaceArea(x: face.x / Double(picture.width), y: face.y / Double(picture.height),
                                width: face.width / Double(picture.width), height: face.height / Double(picture.height))
            guard face.isClear, let straight = face.straight(in: picture) else { return FoundFace(area: area) }
            let print = try models.recognizer(straight, channels: [0, 1, 2]).values.first ?? []
            let length = print.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return FoundFace(area: area, print: length > 0 ? print.map { $0 / length } : nil)
        }
    }

    private func see(_ picture: Pixels, with model: Model) throws -> [SeenFace] {
        let scale = Double(Self.side) / Double(max(picture.width, picture.height))
        let shrink = Similarity(a: scale, b: 0, dx: 0, dy: 0), back = shrink.inverse
        // YuNet wants blue first. With red first it still finds most faces.
        let output = try model(picture.drawn(shrink, width: Self.side, height: Self.side), channels: [2, 1, 0])
        let levels = YuNet.strides.compactMap { stride -> YuNet.Level? in
            guard let classes = output["cls_\(stride)"], let objects = output["obj_\(stride)"],
                  let boxes = output["bbox_\(stride)"], let points = output["kps_\(stride)"] else { return nil }
            return YuNet.Level(stride: stride, classes: classes, objects: objects, boxes: boxes, points: points)
        }
        return YuNet.faces(levels, side: Self.side, confidence: SeenFace.leastConfidence).map { face in
            SeenFace(x: face.x / scale, y: face.y / scale, width: face.width / scale, height: face.height / scale,
                     confidence: face.confidence, points: face.points.map { back($0) })
        }
    }

    private func loaded() async throws -> (finder: Model, recognizer: Model) {
        if let models { return models }
        let new = try await (finder: Model("yunet"), recognizer: Model("sface"))
        models = new
        return new
    }
}

/// A Core ML model that takes one picture. Core ML allows several threads to
/// use one.
private struct Model: @unchecked Sendable {
    private let model: MLModel

    init(_ name: String) async throws {
        guard let package = Bundle.module.url(forResource: name, withExtension: "mlpackage", subdirectory: "Models") else { throw CocoaError(.fileNoSuchFile) }
        let configuration = MLModelConfiguration()
        // An iPhone doesn't let an app in the background use its graphics.
        configuration.computeUnits = .cpuAndNeuralEngine
        model = try await MLModel(contentsOf: Self.compiled(package), configuration: configuration)
    }

    /// Compiles the model once and keeps the result in the caches.
    private static func compiled(_ package: URL) async throws -> URL {
        // Each model has another ID, so that a new version of the app doesn't
        // take the old one.
        struct Manifest: Decodable { var rootModelIdentifier: String }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: package.appending(path: "Manifest.json")))
        let folder = URL.cachesDirectory.appending(path: "GalleryFaces", directoryHint: .isDirectory)
        let result = folder.appending(path: "\(manifest.rootModelIdentifier).mlmodelc", directoryHint: .isDirectory)
        guard !FileManager.default.fileExists(atPath: result.path) else { return result }
        let new = try await MLModel.compileModel(at: package)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try FileManager.default.moveItem(at: new, to: result) } catch {
            // Another copy of the app may have been first.
            guard FileManager.default.fileExists(atPath: result.path) else { throw error }
        }
        return result
    }

    /// - Parameter channels: the order in which the model wants red, green and
    ///   blue, as bytes. Both models scale them themselves.
    func callAsFunction(_ picture: Pixels, channels: [Int]) throws -> [String: [Float]] {
        let area = picture.width * picture.height
        let input = MLShapedArray<Float>(unsafeUninitializedShape: [1, 3, picture.height, picture.width]) { buffer, _ in
            for index in 0..<area {
                for (place, channel) in channels.enumerated() { buffer[place * area + index] = Float(picture.bytes[index * 3 + channel]) }
            }
        }
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["picture": MLMultiArray(input)]))
        var result: [String: [Float]] = [:]
        for name in output.featureNames {
            if let array = output.featureValue(for: name)?.multiArrayValue { result[name] = MLShapedArray<Float>(converting: array).scalars }
        }
        return result
    }
}

extension Pixels {
    /// A picture from a file, the right way up.
    init?(_ data: Data) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let width = image.width, height = image.height
        var four = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = four.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        var three = [UInt8](repeating: 0, count: width * height * 3)
        for index in 0..<(width * height) { for channel in 0..<3 { three[index * 3 + channel] = four[index * 4 + channel] } }
        self.init(width: width, height: height, bytes: three)
    }
}
#endif
