#if canImport(CoreML) && canImport(Vision)
import Foundation
import GalleryLibrary
@testable import GallerySample
@testable import GalleryTags
import Testing
import Vision

/// With the model that's in the app's folder, and the sample's drawn photos.
@Suite(.serialized) struct ModelTaggerTests {
    private static let tagger = ModelTagger(
        model: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../App/Resources/SigLIP2.mlpackage").standardizedFileURL)

    /// A label that Apple renamed would find nothing anymore.
    @Test func theClassifierHasEveryLabel() throws {
        let known = Set(ClassifyImageRequest().supportedIdentifiers)
        #expect(try TagFinder.own().list.labels.keys.filter { !known.contains($0) }.sorted() == [])
    }

    @Test(arguments: KnownPicture.all) func theModelSaysWhatItSaidInTheTools(picture: KnownPicture) async throws {
        let numbers = try await Self.tagger.numbers(for: SampleContent.picture(named: picture.name))
        #expect(numbers.count == TagChooser.size)
        #expect(zip(numbers, picture.unit).reduce(0) { $0 + $1.0 * $1.1 } > 0.99)
    }

    @Test func aBrokenPictureIsAnError() async {
        await #expect(throws: (any Error).self) { try await Self.tagger.clues(in: Data("no picture".utf8)) }
    }

    /// The simulator can't run the classifier.
    #if !targetEnvironment(simulator)
    @Test func aLighthouseIsOne() async throws {
        let clues = try await Self.tagger.clues(in: SampleContent.picture(named: "lighthouse"))
        #expect(try await Self.tagger.tags(for: clues).contains("Places/City/Lighthouse"))
    }
    #endif
}
#endif
