import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// The outlines of all countries, for a small map that needs no map service.
/// They come with the app, so nobody learns which part it shows.
public final class WorldOutline: Sendable {
    public static let shared = WorldOutline(
        Bundle.module.url(forResource: "world", withExtension: "bin", subdirectory: "World"))

    /// Around one island, or one part of a country.
    private struct Outline {
        /// On a map of the whole world, from 0 to 1. Past the date line, it's more than 1.
        var points: [CGPoint]
        var bounds: CGRect
    }

    private let outlines: [Outline]

    /// - Parameter file: outlines from `Kit/tools/world.py`. Without them, the map is all sea.
    init(_ file: URL?) { outlines = file.flatMap { try? Data(contentsOf: $0) }.flatMap(Self.read) ?? [] }

    /// The outlines that show in the frame, in its points. They're closed, and
    /// leave out what's too small to see.
    public func lines(in frame: MapFrame) -> [[CGPoint]] {
        // What's farther out moves to here, where it doesn't show.
        let shown = CGRect(x: 0, y: 0, width: frame.width, height: frame.height).insetBy(dx: -40, dy: -40)
        var lines: [[CGPoint]] = []
        for outline in outlines {
            // The same part of the world can be left and right of the date line.
            for turn in [-1.0, 0, 1] {
                let start = frame.point(outline.bounds.minX + turn, outline.bounds.minY)
                let end = frame.point(outline.bounds.maxX + turn, outline.bounds.maxY)
                guard start.x < shown.maxX, end.x > shown.minX, start.y < shown.maxY, end.y > shown.minY,
                    max(end.x - start.x, end.y - start.y) > 1
                else { continue }
                var line: [CGPoint] = []
                for point in outline.points {
                    var point = frame.point(point.x + turn, point.y)
                    point.x = min(max(point.x, shown.minX), shown.maxX)
                    point.y = min(max(point.y, shown.minY), shown.maxY)
                    if let last = line.last, abs(point.x - last.x) + abs(point.y - last.y) < 0.7 { continue }
                    line.append(point)
                }
                if line.count > 2 { lines.append(line) }
            }
        }
        return lines
    }

    /// The layout is in `Kit/tools/world.py`. Nil when the file isn't one.
    private static func read(_ data: Data) -> [Outline]? {
        guard data.count >= 8, data.prefix(4) == Data("WLD1".utf8) else { return nil }
        return data.withUnsafeBytes { bytes in
            var place = 4
            func number<T: FixedWidthInteger>(_ type: T.Type) -> T? {
                guard place + MemoryLayout<T>.size <= bytes.count else { return nil }
                defer { place += MemoryLayout<T>.size }
                return T(littleEndian: bytes.loadUnaligned(fromByteOffset: place, as: T.self))
            }
            guard let count = number(UInt32.self) else { return nil }
            var outlines: [Outline] = []
            for _ in 0..<count {
                guard let length = number(UInt32.self), length > 0 else { return nil }
                var points: [CGPoint] = []
                for _ in 0..<length {
                    guard let longitude = number(Int16.self), let latitude = number(Int16.self) else { return nil }
                    points.append(
                        CGPoint(x: (Double(longitude) / 100 + 180) / 360, y: Mercator.y(Double(latitude) / 100)))
                }
                let xs = points.map(\.x), ys = points.map(\.y)
                let left = xs.min() ?? 0, top = ys.min() ?? 0
                let size = CGSize(width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - top)
                outlines.append(Outline(points: points, bounds: CGRect(origin: CGPoint(x: left, y: top), size: size)))
            }
            return outlines
        }
    }
}
