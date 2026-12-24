#if canImport(CoreML)
    import CoreML
    import FaceCore

    /// A Core ML model that takes one picture.
    struct Model {
        private let model: MLModel

        /// Compiles the model the first time and keeps the result next to it.
        init(_ package: URL) async throws {
            let compiled = package.deletingPathExtension().appendingPathExtension("mlmodelc")
            if !FileManager.default.fileExists(atPath: compiled.path) {
                try await FileManager.default.moveItem(at: MLModel.compileModel(at: package), to: compiled)
            }
            model = try MLModel(contentsOf: compiled, configuration: MLModelConfiguration())
        }

        /// - Parameters:
        ///   - channels: the order in which the model wants red, green and blue.
        ///   - value: what the model gets for a byte.
        func callAsFunction(_ picture: Pixels, channels: [Int] = [0, 1, 2], value: (UInt8) -> Float) throws -> [String: [Float]] {
            let shape = [1, 3, picture.height, picture.width]
            let values = (0...255).map { value(UInt8($0)) }, area = picture.width * picture.height
            let input = MLShapedArray<Float>(unsafeUninitializedShape: shape) { buffer, _ in
                for index in 0..<area {
                    for (place, channel) in channels.enumerated() {
                        buffer[place * area + index] = values[Int(picture.bytes[index * 3 + channel])]
                    }
                }
            }
            let provider = try MLDictionaryFeatureProvider(dictionary: ["picture": MLMultiArray(input)])
            let output = try model.prediction(from: provider)
            var result: [String: [Float]] = [:]
            for name in output.featureNames {
                if let array = output.featureValue(for: name)?.multiArrayValue {
                    result[name] = MLShapedArray<Float>(converting: array).scalars
                }
            }
            return result
        }
    }

    /// Finds faces with YuNet.
    public struct YuNetFinder {
        private static let side = 1024
        private let model: Model

        public init(models: URL) async throws { model = try await Model(models.appending(path: "yunet.mlpackage")) }

        public func faces(in picture: Pixels, confidence: Double = 0.7) throws -> [FoundFace] {
            let scale = Double(Self.side) / Double(max(picture.width, picture.height))
            let shrink = Similarity(a: scale, b: 0, dx: 0, dy: 0)
            // YuNet wants blue first.
            let output = try model(picture.drawn(shrink, width: Self.side, height: Self.side), channels: [2, 1, 0]) { Float($0) }
            let levels = YuNet.strides.compactMap { stride -> YuNet.Level? in
                guard let classes = output["cls_\(stride)"], let objects = output["obj_\(stride)"],
                    let boxes = output["bbox_\(stride)"], let points = output["kps_\(stride)"]
                else { return nil }
                return YuNet.Level(stride: stride, classes: classes, objects: objects, boxes: boxes, points: points)
            }
            return YuNet.faces(levels, side: Self.side, confidence: confidence).map { face in
                FoundFace(
                    x: face.x / scale, y: face.y / scale, width: face.width / scale, height: face.height / scale,
                    confidence: face.confidence, points: face.points.map(shrink.inverse.callAsFunction))
            }
        }
    }

    /// Makes the fingerprint of a face, so that two of one person are alike.
    public struct Recognizer {
        public enum Kind: String, CaseIterable, Sendable {
            case sface, auraface
            public var name: String { self == .sface ? "SFace" : "AuraFace" }
        }

        public let kind: Kind
        private let model: Model

        /// Nil when the model isn't there.
        public init?(_ kind: Kind, models: URL) async throws {
            let package = models.appending(path: "\(kind.rawValue).mlpackage")
            guard FileManager.default.fileExists(atPath: package.path) else { return nil }
            self.kind = kind
            model = try await Model(package)
        }

        /// - Parameter face: from `FoundFace.straight(in:)`.
        public func fingerprint(_ face: Pixels) throws -> [Float] {
            // SFace scales the bytes itself, AuraFace wants them from -1 to 1.
            let output = try model(face) { kind == .sface ? Float($0) : (Float($0) - 127.5) / 127.5 }
            return unit(output.values.first ?? [])
        }
    }
#endif
