#if canImport(Vision)
import Foundation
import Vision

/// Finds tags with the classifier that's part of the system. The picture
/// doesn't leave the device.
public struct SystemTagger: PhotoTagger {
    public init() {}

    public func labels(in picture: Data) async throws -> [String] {
        try await ClassifyImageRequest().perform(on: picture)
            // Rather no tag than a wrong one.
            .filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }
            .map(\.identifier)
    }
}
#endif
