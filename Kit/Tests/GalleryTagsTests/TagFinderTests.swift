import Foundation
import GalleryLibrary
@testable import GalleryTags
import Testing

/// Numbers that the tools worked out for a drawn photo of the sample, and what
/// they made of them.
struct KnownPicture: Decodable, Sendable, CustomTestStringConvertible {
    var name: String
    /// What SigLIP 2 says about it, one byte for each number.
    var numbers: Data
    /// How sure `learn.py` is of the ten best tags.
    var sure: [String: Float]

    var testDescription: String { name }
    var unit: [Float] { TagChooser.unit(numbers.map { Float(Int8(bitPattern: $0)) }) }

    static let all: [KnownPicture] = {
        guard let file = Bundle.module.url(forResource: "pictures", withExtension: "json", subdirectory: "Numbers"), let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([KnownPicture].self, from: data)) ?? []
    }()
}

@Suite struct TagFinderTests {
    private let finder: TagFinder
    init() throws { finder = try .own() }

    @Test func theListSaysWhatItMeans() {
        let list = TagList("""
            # A comment
            Animals
                Dog | a dog | dog beagle
                Fish | | fish

            Places/Historic
                Columns | ancient stone columns
            """)
        #expect(list.paths == ["Animals/Dog", "Places/Historic/Columns"])
        #expect(list.labels == ["dog": "Animals/Dog", "beagle": "Animals/Dog", "fish": "Animals/Fish"])
    }

    @Test func everyTagIsThereOnce() {
        let list = finder.list, all = Set(list.paths).union(list.labels.values)
        #expect(Set(list.paths).count == list.paths.count)
        // The library takes tags with the same ends for one.
        #expect(Set(all.map { [$0.split(separator: "/").first, $0.split(separator: "/").last] }).count == all.count)
        #expect(all.allSatisfy { (2...3).contains($0.split(separator: "/").count) && !$0.contains("_") })
        #expect(all.isSuperset(of: TagFinder.background))
        #expect(list.labels["sand_dune"] == "Nature/Land/Sand Dune" && list.labels["deejay"] == "Activities/DJ")
    }

    @Test(arguments: KnownPicture.all) func itsAsSureAsTheTools(picture: KnownPicture) {
        let sure = Dictionary(uniqueKeysWithValues: zip(finder.list.paths, finder.chooser.sureness(of: picture.unit)))
        #expect(picture.sure.count == 10)
        for (tag, value) in picture.sure { #expect(abs((sure[tag] ?? 0) - value) < 0.01, "\(tag)") }
    }

    @Test func backgroundGoesWhenThereIsMore() {
        func tags(_ labels: String...) -> [String] { finder.tags(for: Clues(version: 1, labels: labels, numbers: [])) }
        #expect(tags("cloudy", "grass", "structure") == ["Nature/Plants/Grass", "Nature/Sky/Clouds"])
        #expect(tags("cloudy", "grass", "ruins") == ["Places/Historic/Ruins"])
        #expect(tags("beagle", "adult_cat", "cat") == ["Animals/Cat", "Animals/Dog"])
        #expect(tags("structure") == [])
    }
}

/// What Pillow 13 makes of a small pattern.
@Test(arguments: [
    (9, 7, [15, 41, 71, 97, 30, 56, 86, 112, 54, 80, 110, 136, 80, 106, 136, 162, 44, 123, 161, 62, 80, 158, 132, 72, 130, 163, 65, 122, 177, 139, 93, 169,
            73, 137, 103, 129, 132, 116, 143, 105, 148, 115, 142, 121, 120, 146, 112, 176]),
    (3, 5, [2, 10, 20, 28, 12, 20, 30, 38, 25, 33, 43, 51, 41, 49, 59, 67, 6, 30, 60, 84, 32, 56, 86, 110, 61, 85, 115, 139, 93, 117, 147, 171,
            9, 50, 98, 139, 52, 93, 141, 182, 97, 138, 186, 227, 146, 187, 163, 84]),
]) func squeezesLikeThePillowLibrary(width: Int, height: Int, expected: [Float]) {
    var bytes: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            let base = y * 7 + x * 13
            for times in [1, 3, 5, 0] { bytes.append(UInt8((base * times + y * y) % 256)) }
        }
    }
    let found = Squeeze.square(bytes, width: width, height: height, side: 4)
    #expect(found.count == expected.count && zip(found, expected).allSatisfy { abs($0 - $1) <= 1 })
}
