import Foundation
import GalleryModel
import Testing

@Test func aChoiceStartsWithTheFavorites() throws {
    var photos = (0..<4).map { Photo(id: "photo:\($0)", name: "", width: 1, height: 1, added: .now) }
    photos[2].isFavorite = true
    var choice = try #require(SimilarChoice(photos))
    #expect(choice.keep == ["photo:2"] && choice.current == "photo:0" && !choice.isPicked)

    choice.move(-1)
    #expect(choice.place == 0)
    choice.move(1)
    choice.toggle()
    #expect(choice.keep == ["photo:1", "photo:2"] && choice.trash == ["photo:0", "photo:3"])
    #expect(choice.neighbors == ["photo:2", "photo:0", "photo:3"])
    choice.toggle()
    #expect(choice.keep == ["photo:2"])
    #expect(SimilarChoice([]) == nil)
}
