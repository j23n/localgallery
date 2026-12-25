#if canImport(Vision)
import Foundation
import Vision

/// The classifier that's part of the system. It knows 1,300 plain things, and
/// few sights.
enum Classifier {
    /// Its names for what it sees, such as `sand_dune`.
    static func labels(in picture: Data) async throws -> [String] {
        try await ClassifyImageRequest().perform(on: picture)
            // Rather no tag than a wrong one.
            .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }
            .map(\.identifier)
    }
}
#endif
