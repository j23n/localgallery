#if canImport(CoreML) && canImport(Vision)
import CoreGraphics
import CoreML
import Foundation
import GalleryLibrary
import ImageIO

/// Finds tags with SigLIP 2, which is part of the app, and with the system's
/// classifier. The picture doesn't leave the device.
public actor ModelTagger: PhotoTagger {
    public nonisolated let version = 2
    public nonisolated let cluesVersion = 1

    private static let side = 256

    private let file: URL
    private var model: MLModel?
    private var finder: TagFinder?

    /// - Parameter model: the compiled model, or the package it's made from.
    ///   Compiling takes some seconds, so an app brings the compiled one.
    public init(model: URL) { file = model }

    public func clues(in picture: Data) async throws -> Clues {
        let numbers = try await numbers(for: picture)
        return try await Clues(version: cluesVersion, labels: Classifier.labels(in: picture), numbers: numbers)
    }

    public func tags(for clues: Clues) throws -> [String] {
        let finder = try finder ?? .own()
        self.finder = finder
        return finder.tags(for: clues)
    }

    /// What SigLIP 2 says about a picture, of length 1.
    func numbers(for picture: Data) async throws -> [Float] {
        let model = try await loaded()
        guard let pixels = Self.pixels(of: picture) else { throw CocoaError(.fileReadCorruptFile) }
        return try Self.numbers(for: pixels, with: model)
    }

    private static func numbers(for pixels: [Float], with model: MLModel) throws -> [Float] {
        let input = MLShapedArray<Float>(scalars: pixels, shape: [1, 3, side, side])
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["picture": MLMultiArray(input)]))
        guard let numbers = output.featureValue(for: "numbers")?.multiArrayValue else { throw CocoaError(.fileReadCorruptFile) }
        return TagChooser.unit(MLShapedArray<Float>(converting: numbers).scalars)
    }

    private func loaded() async throws -> MLModel {
        if let model { return model }
        let configuration = MLModelConfiguration()
        // An iPhone doesn't let an app in the background use its graphics.
        configuration.computeUnits = .cpuAndNeuralEngine
        let isCompiled = file.pathExtension == "mlmodelc"
        let new = try await MLModel(contentsOf: isCompiled ? file : MLModel.compileModel(at: file), configuration: configuration)
        model = new
        return new
    }

    /// The whole picture the right way up, squeezed into a square: all red
    /// numbers, then green, then blue, from -1 to 1.
    private static func pixels(of picture: Data) -> [Float]? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side * 4,
        ]
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        return Squeeze.square(bytes, width: width, height: height, side: side).map { $0 / 127.5 - 1 }
    }
}
#endif
