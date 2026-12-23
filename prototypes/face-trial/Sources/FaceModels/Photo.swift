#if canImport(CoreML)
    import FaceCore
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers
    import Vision

    /// A photo the right way up, as large as LocalGallery's previews.
    public struct Photo {
        public let image: CGImage
        public let pixels: Pixels

        public init?(_ file: URL, longestSide: Int = 2048) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide,
            ]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            self.init(image)
        }

        public init?(_ image: CGImage) {
            let width = image.width, height = image.height
            var four = [UInt8](repeating: 0, count: width * height * 4)
            let isDrawn = four.withUnsafeMutableBytes { buffer in
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard isDrawn else { return nil }
            var three = [UInt8](repeating: 0, count: width * height * 3)
            for index in 0..<(width * height) { for channel in 0..<3 { three[index * 3 + channel] = four[index * 4 + channel] } }
            self.image = image
            pixels = Pixels(width: width, height: height, bytes: three)
        }

        /// The face with some room around it, as a JPEG.
        public func portrait(of face: FoundFace, side: Int = 160) -> Data? {
            let room = max(face.width, face.height) * 1.5
            let area = CGRect(
                x: face.x + face.width / 2 - room / 2, y: face.y + face.height / 2 - room / 2, width: room, height: room)
            guard let part = image.cropping(to: area.integral),
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            // A face at the edge has less room on that side.
            let scale = Double(side) / Double(max(part.width, part.height))
            let size = CGSize(width: Double(part.width) * scale, height: Double(part.height) * scale)
            context.draw(
                part, in: CGRect(x: (Double(side) - size.width) / 2, y: (Double(side) - size.height) / 2, width: size.width, height: size.height))
            let data = NSMutableData()
            guard let result = context.makeImage(),
                let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            return CGImageDestinationFinalize(destination) ? data as Data : nil
        }
    }

    /// Finds faces with Apple's Vision.
    public struct AppleFinder {
        public init() {}

        public func faces(in photo: Photo) throws -> [FoundFace] {
            let request = VNDetectFaceLandmarksRequest()
            try VNImageRequestHandler(cgImage: photo.image).perform([request])
            let size = CGSize(width: photo.image.width, height: photo.image.height)
            return (request.results ?? []).compactMap { face in
                guard let points = Self.points(face, size) else { return nil }
                let box = face.boundingBox
                // Vision counts from the bottom.
                return FoundFace(
                    x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width,
                    height: box.height * size.height, confidence: Double(face.confidence), points: points)
            }
        }

        /// The five points that the recognizers go by.
        private static func points(_ face: VNFaceObservation, _ size: CGSize) -> [Point]? {
            func all(_ region: VNFaceLandmarkRegion2D?) -> [Point] {
                (region?.pointsInImage(imageSize: size) ?? []).map { Point($0.x, size.height - $0.y) }
            }
            func middle(_ points: [Point]) -> Point? {
                guard !points.isEmpty else { return nil }
                let count = Double(points.count)
                return Point(points.reduce(0) { $0 + $1.x } / count, points.reduce(0) { $0 + $1.y } / count)
            }
            guard let marks = face.landmarks, var one = middle(all(marks.leftEye)), var other = middle(all(marks.rightEye)),
                let mouth = middle(all(marks.outerLips))
            else { return nil }
            // The first eye is the one on the left when the mouth is below them.
            if (other.x - one.x) * (mouth.y - one.y) - (other.y - one.y) * (mouth.x - one.x) < 0 { swap(&one, &other) }
            func along(_ point: Point) -> Double { point.x * (other.x - one.x) + point.y * (other.y - one.y) }
            func down(_ point: Point) -> Double { (point.x - one.x) * (mouth.x - one.x) + (point.y - one.y) * (mouth.y - one.y) }
            let lips = all(marks.outerLips)
            guard let nose = all(marks.noseCrest).max(by: { down($0) < down($1) }),
                let left = lips.min(by: { along($0) < along($1) }), let right = lips.max(by: { along($0) < along($1) })
            else { return nil }
            return [one, other, nose, left, right]
        }
    }
#endif
