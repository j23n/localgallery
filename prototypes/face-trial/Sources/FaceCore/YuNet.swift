#if canImport(Darwin)
    import Darwin
#else
    import Glibc
#endif

/// Reads faces out of what the YuNet model says.
public enum YuNet {
    /// The model looks at squares of 8, 16 and 32 pixels.
    public static let strides = [8, 16, 32]

    /// What the model says for squares of one size, row by row.
    public struct Level: Sendable {
        public var stride: Int
        /// Two numbers whose mean is the confidence, one of each per square.
        public var classes, objects: [Float]
        /// Four numbers per square: the middle and the size.
        public var boxes: [Float]
        /// Ten numbers per square: five points.
        public var points: [Float]

        public init(stride: Int, classes: [Float], objects: [Float], boxes: [Float], points: [Float]) {
            self.stride = stride
            self.classes = classes
            self.objects = objects
            self.boxes = boxes
            self.points = points
        }
    }

    /// - Parameter side: the side of the square picture that the model saw.
    public static func faces(_ levels: [Level], side: Int, confidence least: Double) -> [FoundFace] {
        var found: [FoundFace] = []
        for level in levels {
            let columns = side / level.stride, stride = Double(level.stride)
            for index in level.classes.indices {
                let product = min(max(Double(level.classes[index]), 0), 1) * min(max(Double(level.objects[index]), 0), 1)
                let confidence = product.squareRoot()
                guard confidence >= least else { continue }
                let column = Double(index % columns), row = Double(index / columns)
                func box(_ part: Int) -> Double { Double(level.boxes[index * 4 + part]) }
                let width = exp(box(2)) * stride, height = exp(box(3)) * stride
                let points = (0..<5).map { point in
                    Point((column + Double(level.points[index * 10 + point * 2])) * stride,
                          (row + Double(level.points[index * 10 + point * 2 + 1])) * stride)
                }
                found.append(FoundFace(x: (column + box(0)) * stride - width / 2, y: (row + box(1)) * stride - height / 2,
                                       width: width, height: height, confidence: confidence, points: points))
            }
        }
        // The model finds each face several times. The surest one stays.
        var result: [FoundFace] = []
        for face in found.sorted(by: { $0.confidence > $1.confidence }) where !result.contains(where: { $0.overlap(face) > 0.3 }) {
            result.append(face)
        }
        return result
    }
}
