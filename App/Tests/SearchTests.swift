import GalleryModel
import Testing

@testable import LocalGallery

@MainActor @Test func aSearchTakesPeopleTagsAndDatesTogether() async throws {
    let library = try await openSample()
    func found(_ search: PhotoSearch) -> [EntityID] { library.photos(in: .search(search)).map(\.id) }
    #expect(found(PhotoSearch(tags: ["Nature/Lake"], dates: .month(2026, 10))).contains("photo:lake"))
    #expect(found(PhotoSearch(tags: ["Nature/Lake"], dates: .year(1999))).isEmpty)
    #expect(found(PhotoSearch(people: ["person:tom"])) == library.photos(in: .person("person:tom")).map(\.id))
    #expect(library.index.years == [2026, 1999])
}

@MainActor @Test func typedTextOffersWhatItMayMean() async throws {
    let library = try await openSample()
    func offers(_ search: PhotoSearch) -> [SearchSuggestion] { library.suggestions(for: search) }

    let lena = try #require(library.index.people["person:lena"])
    #expect(offers(PhotoSearch(text: "len")).map(\.what) == [.person(lena)])
    #expect(offers(PhotoSearch(text: " ")).isEmpty)
    #expect(offers(PhotoSearch(text: "october 2026")).map(\.what) == [.dates(.month(2026, 10))])

    // The last word is enough, and the others stay as text.
    let lake = try #require(offers(PhotoSearch(text: "eibsee lake")).first { $0.what == .tag("Nature/Lake") })
    #expect(lake.search == PhotoSearch(text: "eibsee", tags: ["Nature/Lake"]))

    // Who is chosen already isn't offered again.
    #expect(offers(PhotoSearch(text: "len", people: ["person:lena"])).isEmpty)
}

@Test func datesHaveShortNames() {
    #expect(Words.dates(.year(2026)) == "2026")
    #expect(Words.lastTag("Nature/Lake") == "Lake")
    #expect(Words.tag("Nature/Lake") == "Nature › Lake")
}
