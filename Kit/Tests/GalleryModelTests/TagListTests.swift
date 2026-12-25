import Foundation
import Testing

@testable import GalleryModel

private func list(_ tags: [String]...) -> TagList {
    TagList(
        tags.enumerated().map { index, tags in
            Photo(id: "photo:\(index)", name: "", width: 1, height: 1, added: Date(timeIntervalSince1970: 0), tags: tags)
        })
}

@Test func tagsOnTheMostPhotosComeFirst() {
    let tags = list(["Home", "Nature/Lake"], ["Nature/Lake", "Family"], ["Nature/Lake", "Home"])
    #expect(tags.tags == ["Nature/Lake", "Home", "Family"])
    #expect(tags.matching("") == tags.tags)
    #expect(tags.matching("", without: ["Home"]) == ["Nature/Lake", "Family"])
}

@Test func aTextFindsTagsByTheStartOfTheirWords() {
    let tags = list(["Nature/Lake", "Animals/Bird Of Prey", "Things/Scarf", "Places/Café"])
    #expect(tags.matching("la") == ["Nature/Lake"])
    #expect(tags.matching("nature › l") == ["Nature/Lake"])
    #expect(tags.matching("prey bird") == ["Animals/Bird Of Prey"])
    #expect(tags.matching("cafe") == ["Places/Café"])
    #expect(tags.matching("car").isEmpty)
}

@Test func aTypedTagIsTheOneThatIsThere() {
    let tags = list(["Nature/Lake"])
    #expect(tags.tag(for: "lake") == "Nature/Lake")
    #expect(tags.tag(for: " nature › lake ") == "Nature/Lake")
    #expect(tags.tag(for: "Lakes") == "Lakes")
    #expect(tags.tag(for: "Trips / Lake") == "Trips/Lake")
    #expect(tags.tag(for: " / ") == "")
    #expect(TagList.name(of: "Places/Historic/Aqueduct") == "Aqueduct")
}
