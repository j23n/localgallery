import Foundation
import GalleryModel
import Testing

private func photo(
    _ id: String, _ date: Date = .now, offset: Int = 0, tags: [String] = [], people: [String] = [], caption: String = ""
) -> Photo {
    Photo(
        id: id, name: id, width: 1, height: 1, added: date, taken: CaptureDate(date: date, offset: offset),
        caption: caption, tags: tags, people: people)
}

private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    PhotoDay(year, month, day).noon(in: .gmt).addingTimeInterval(Double(hour - 12) * 3600 + Double(minute) * 60)
}

@Test func aPhotoHasToFitTheWholeSearch() {
    let both = photo("both", utc(2026, 10, 9, 12), tags: ["Nature/Lake"], people: ["ada", "tom"], caption: "Eibsee")
    let one = photo("one", utc(2026, 10, 9, 12), tags: ["Nature/Forest"], people: ["ada"])
    let photos = [both, one]
    func found(_ search: PhotoSearch) -> [String] { SearchTexts(photos, people: ["ada": "Ada"]).found(search).map(\.id) }

    #expect(found(PhotoSearch()) == ["both", "one"])
    #expect(found(PhotoSearch(people: ["ada"])) == ["both", "one"])
    #expect(found(PhotoSearch(people: ["ada", "tom"])) == ["both"])
    #expect(found(PhotoSearch(tags: ["Nature"])) == ["both", "one"])
    #expect(found(PhotoSearch(tags: ["Nature", "Nature/Forest"])) == ["one"])
    #expect(found(PhotoSearch(text: "eib", people: ["ada"], dates: .month(2026, 10))) == ["both"])
    #expect(found(PhotoSearch(text: "eib", dates: .year(2025))).isEmpty)
}

@Test func aSearchFindsNamesCaptionsTagsPeopleAndPlaces() {
    var seen = photo("IMG_1.JPG", tags: ["Nature/Alpine lake"], people: ["ruth", "nobody"], caption: "Café am See\nStraße")
    seen.place = Place(latitude: 52.5, longitude: 13.4)
    // Around it, so that a text of one photo doesn't count for the next.
    let photos = [photo("before", caption: "Tom"), seen, photo("after", caption: "Sunset")]
    let texts = SearchTexts(photos, people: ["ruth": "Ruth Ann"]) { $0.latitude > 0 ? "Berlin, Germany" : nil }
    func finds(_ text: String) -> Bool { texts.found(PhotoSearch(text: text)).map(\.id) == ["IMG_1.JPG"] }

    for text in ["img_1", "cafe ruth", "CAFÉ", "cafe\u{301}", "strasse", "lake", "nat alp", "ann", "ruth berlin", "germ"] {
        #expect(finds(text), "\(text)")
    }
    // A tag counts from the start of a word, and each word has to be somewhere.
    for text in ["ake", "cafe tom", "nature/alpine", "jpgcaf", "nobody", "x"] { #expect(!finds(text), "\(text)") }
    #expect(texts.found(PhotoSearch(text: "sun")).map(\.id) == ["after"])
    #expect(SearchTexts([], people: [:]).found(PhotoSearch(text: "a")).isEmpty)
}

@Test func aSearchWithoutAnythingIsEmpty() {
    var search = PhotoSearch(text: "  ")
    #expect(search.isEmpty && !search.hasFilters)
    search.toggle(person: "ada")
    search.toggle(tag: "Nature")
    #expect(!search.isEmpty && search.people == ["ada"] && search.tags == ["Nature"])
    search.toggle(person: "ada")
    search.toggle(tag: "Nature")
    #expect(search.isEmpty)
}

@Test func daysCountWhereThePhotoWasTaken() {
    // Half past midnight on October 10 in Berlin is still October 9 in UTC.
    let night = photo("night", utc(2026, 10, 9, 22, 30), offset: 7200)
    let evening = photo("evening", utc(2026, 10, 10, 21, 59), offset: 7200)
    let next = photo("next", utc(2026, 10, 10, 22), offset: 7200)
    let day = PhotoDay(2026, 10, 10)
    let search = PhotoSearch(dates: PhotoDates(day, day))
    #expect(SearchTexts([night, evening, next], people: [:]).found(search).map(\.id) == ["night", "evening"])
}

@Test func datesKnowMonthsAndYears() {
    #expect(PhotoDates.month(2028, 2).last == PhotoDay(2028, 2, 29))
    #expect(PhotoDates.month(2026, 12).last == PhotoDay(2026, 12, 31))
    #expect(PhotoDates.month(2026, 12).wholeMonth == PhotoDay(2026, 12, 1))
    #expect(PhotoDates.year(2026).wholeYear == 2026 && PhotoDates.year(2026).wholeMonth == nil)
    #expect(PhotoDates.last(days: 30, today: PhotoDay(2026, 3, 1)).first == PhotoDay(2026, 1, 31))
    #expect(PhotoDates.last(days: 1, today: PhotoDay(2026, 3, 1)).first == PhotoDay(2026, 3, 1))
    // The wrong way around is fine.
    #expect(PhotoDates(PhotoDay(2026, 5, 2), PhotoDay(2025, 6, 3)).first == PhotoDay(2025, 6, 3))
}

@Test func theChoicesCountEachPhotoOnce() {
    let choices = SearchChoices([
        photo("1", tags: ["Nature/Lake", "Nature/Sunset", "Home"], people: ["ada", "ada"]),
        photo("2", tags: ["Nature/Lake/Alpine", "Nature 2"], people: ["ada", "tom"]),
    ])
    #expect(choices.people == ["ada": 2, "tom": 1])
    #expect(choices.tags.map(\.tag) == [
        "Home", "Nature", "Nature/Lake", "Nature/Lake/Alpine", "Nature/Sunset", "Nature 2",
    ])
    #expect(choices.tags.map(\.photos) == [1, 2, 2, 1, 1, 1])
    // Every photo of Nature has Lake, so Nature alone says less.
    #expect(choices.mainTags(2).map(\.tag) == ["Nature/Lake", "Home"])
}

@Test func aTypedTextFindsTags() {
    let tag = TagCount(tag: "Places/Historic/Aqueduct", photos: 1)
    #expect(tag.fits("aqu") && tag.fits("HIST aqueduct") && tag.fits("places/hist"))
    #expect(!tag.fits("duct") && !tag.fits("historic lake"))
}

@Test func aTypedTextFindsMonthsAndYears() {
    let months = [
        photo("1", utc(2026, 10, 9, 12)), photo("2", utc(2026, 6, 9, 12)), photo("3", utc(2025, 10, 1, 12)),
    ].byMonth()
    func dates(_ text: String) -> [PhotoDates] { months.dates(matching: text, locale: Locale(identifier: "en_US")) }
    #expect(dates("2026") == [.year(2026)])
    #expect(dates("1999").isEmpty && dates("202").isEmpty)
    #expect(dates("oct") == [.month(2026, 10), .month(2025, 10)])
    #expect(dates("October 2025") == [.month(2025, 10)] && dates("2025 oct") == [.month(2025, 10)])
    #expect(dates("ju 2026").isEmpty && dates("june 2025").isEmpty)
    #expect(dates("oct lake").isEmpty && dates("").isEmpty)
}
