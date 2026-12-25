/// Squeezes a picture into a square, as Pillow's bilinear filter does it. The
/// tools use that one, and SigLIP 2 sees a difference between two filters.
enum Squeeze {
    /// - Parameters:
    ///   - bytes: red, green, blue and an unused byte for each pixel, row by row.
    /// - Returns: all red numbers, then green, then blue, from 0 to 255.
    static func square(_ bytes: [UInt8], width: Int, height: Int, side: Int) -> [Float] {
        let across = parts(of: width, side: side), down = parts(of: height, side: side)
        // First each row, then each column.
        var rows = [Float](repeating: 0, count: height * side * 3)
        bytes.withUnsafeBufferPointer { bytes in
            for y in 0..<height {
                for (x, part) in across.enumerated() {
                    for channel in 0..<3 {
                        var sum: Float = 0
                        for (index, weight) in part.weights.enumerated() { sum += Float(bytes[(y * width + part.first + index) * 4 + channel]) * weight }
                        rows[(y * side + x) * 3 + channel] = sum.rounded()
                    }
                }
            }
        }
        var result = [Float](repeating: 0, count: side * side * 3)
        for (y, part) in down.enumerated() {
            for (index, weight) in part.weights.enumerated() {
                let row = (part.first + index) * side * 3
                for x in 0..<side { for channel in 0..<3 { result[(channel * side + y) * side + x] += rows[row + x * 3 + channel] * weight } }
            }
        }
        return result.map { $0.rounded() }
    }

    /// Which of the old pixels make each new one, and how much each counts.
    private static func parts(of length: Int, side: Int) -> [(first: Int, weights: [Float])] {
        let scale = Double(length) / Double(side), reach = max(scale, 1)
        return (0..<side).map { index in
            let middle = (Double(index) + 0.5) * scale
            let first = max(0, Int(middle - reach + 0.5)), end = min(length, Int(middle + reach + 0.5))
            let weights = (first..<end).map { max(0, 1 - abs(Double($0) + 0.5 - middle) / reach) }, sum = weights.reduce(0, +)
            return (first, weights.map { Float($0 / sum) })
        }
    }
}
