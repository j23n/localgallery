/// A place in a picture, in pixels from its top left.
public struct Point: Hashable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// Turns, scales and moves points without bending anything:
/// `x' = a·x - b·y + dx`, `y' = b·x + a·y + dy`.
public struct Similarity: Hashable, Sendable {
    public var a, b, dx, dy: Double

    public init(a: Double, b: Double, dx: Double, dy: Double) {
        self.a = a
        self.b = b
        self.dx = dx
        self.dy = dy
    }

    /// The one that brings points closest to others, by least squares. Nil
    /// when the points are all in one place.
    public init?(from: [Point], to: [Point]) {
        guard from.count == to.count, !from.isEmpty else { return nil }
        let count = Double(from.count)
        func middle(_ points: [Point]) -> Point {
            Point(points.reduce(0) { $0 + $1.x } / count, points.reduce(0) { $0 + $1.y } / count)
        }
        let start = middle(from), end = middle(to)
        var along = 0.0, across = 0.0, spread = 0.0
        for (p, q) in zip(from, to) {
            let px = p.x - start.x, py = p.y - start.y, qx = q.x - end.x, qy = q.y - end.y
            along += px * qx + py * qy
            across += px * qy - py * qx
            spread += px * px + py * py
        }
        guard spread > 0 else { return nil }
        a = along / spread
        b = across / spread
        dx = end.x - a * start.x + b * start.y
        dy = end.y - b * start.x - a * start.y
    }

    public func callAsFunction(_ p: Point) -> Point { Point(a * p.x - b * p.y + dx, b * p.x + a * p.y + dy) }

    public var inverse: Similarity {
        let size = a * a + b * b
        return Similarity(a: a / size, b: -b / size, dx: -(a * dx + b * dy) / size, dy: (b * dx - a * dy) / size)
    }
}

/// A picture as red, green and blue bytes, row by row.
public struct Pixels: Sendable {
    public let width, height: Int
    public var bytes: [UInt8]

    public init(width: Int, height: Int, bytes: [UInt8]) {
        precondition(bytes.count == width * height * 3)
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// Draws the picture through a transform. What's outside of it is black.
    public func drawn(_ transform: Similarity, width: Int, height: Int) -> Pixels {
        let back = transform.inverse
        var result = [UInt8](repeating: 0, count: width * height * 3)
        bytes.withUnsafeBufferPointer { source in
            func value(_ x: Int, _ y: Int, _ channel: Int) -> Double {
                guard x >= 0, y >= 0, x < self.width, y < self.height else { return 0 }
                return Double(source[(y * self.width + x) * 3 + channel])
            }
            for y in 0..<height {
                for x in 0..<width {
                    let from = back(Point(Double(x), Double(y)))
                    guard from.x > -1, from.y > -1, from.x < Double(self.width), from.y < Double(self.height) else { continue }
                    let left = from.x.rounded(.down), top = from.y.rounded(.down)
                    let right = from.x - left, down = from.y - top
                    let column = Int(left), row = Int(top)
                    for channel in 0..<3 {
                        let above = value(column, row, channel) * (1 - right) + value(column + 1, row, channel) * right
                        let below = value(column, row + 1, channel) * (1 - right) + value(column + 1, row + 1, channel) * right
                        result[(y * width + x) * 3 + channel] = UInt8((above * (1 - down) + below * down).rounded())
                    }
                }
            }
        }
        return Pixels(width: width, height: height, bytes: result)
    }
}
