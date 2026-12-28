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

@MainActor @Test func aSearchFindsTheSameBesideTheScreen() async throws {
    let library = try await openSample()
    let search = PhotoSearch(text: "l"), source = PhotoSource.search(search)
    func find() async -> FoundPhotos {
        await library.find(.init(search: search, order: library.order(of: source), version: library.version))
    }
    let first = await find()
    #expect(!first.photos.isEmpty && first.photos == library.photos(in: source))
    #expect(first.suggestions.map(\.what) == library.suggestions(for: search).map(\.what))

    library.setOrder(PhotoOrder(.size), of: source)
    let sizes = await find()
    #expect(sizes.photos.map(\.originalBytes) == first.photos.map(\.originalBytes).sorted(by: >))
    #expect(sizes.photos == library.photos(in: source))
}

@MainActor @Test func aFoundPhotoStaysOpenWhenItNoLongerFits() async throws {
    let library = try await openSample()
    let lake = try #require(library.index.photos["photo:lake"]), caption = PhotoSearch(text: "xylophone")
    await library.perform(.setCaption(lake.id, "Xylophone"))
    #expect(await library.photos(for: caption).map(\.id) == [lake.id])
    await library.perform(.setCaption(lake.id, "Drum"))
    // The photo's own screen keeps it, with what changed.
    #expect(library.photos(in: .search(caption)).map(\.caption) == ["Drum"])
    // The results don't, once they show again.
    #expect(await library.photos(for: caption).isEmpty)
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
    #expect(Words.dates(.month(2026, 10)).contains("2026"))
}

@Test func theSearchCoversTheScreenOnlyWhileItsUsed() {
    var state = SearchState()
    #expect(!state.isSearching)
    state.isPresented = true
    #expect(state.isSearching)
    // Esc, with nothing typed.
    state.isPresented = false
    #expect(!state.isSearching)

    // What was found stays when a click takes the focus from the field.
    state.isPresented = true
    state.search.text = "lake"
    state.isPresented = false
    #expect(state.isSearching && state.search.text == "lake")
    state.search.text = ""
    #expect(!state.isSearching)
}

@Test func theStartPageStaysUnderAList() {
    var state = SearchState()
    state.isPresented = true
    state.filter = .people
    // The list's own field takes the focus.
    state.isPresented = false
    #expect(state.isSearching)
    state.search.toggle(person: "person:ada")
    #expect(state.filter == .people)
    state.search.toggle(person: "person:ada")
    state.filter = nil
    #expect(state.isSearching)

    state.close()
    #expect(!state.isSearching && !state.isPresented && state.search.isEmpty)
}
