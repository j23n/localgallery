import Testing

@testable import GalleryModel

private let lena = PeopleEntry(id: "person:lena", joined: ["person:old"], name: "Lena Berg", contactNames: ["Magdalena Berg"])
private let ada = PeopleEntry(id: "person:ada", name: "Ada")
private let otherAda = PeopleEntry(id: "person:ada-2", name: "ada ")
private let book = PeopleBook([otherAda, lena, ada, PeopleEntry(id: "person:none", name: " ")])

@Test func someoneIsFoundByAnIDThatTheyTookOver() {
    #expect(book.entries.map(\.id) == ["person:ada", "person:ada-2", "person:lena"])
    #expect(book.entry(for: "person:old") == lena)
    #expect(book.entry(for: "person:elsewhere") == nil)
    // After People took them apart again.
    let apart = PeopleBook([lena, PeopleEntry(id: "person:old", name: "Leni")])
    #expect(apart.entry(for: "person:old")?.name == "Leni")
}

@Test func aLinkFromPeopleLeadsToWhoeverIsLinked() {
    let one = Person(id: "1", name: "Lena", peopleID: "person:lena"), two = Person(id: "2", name: "L.", peopleID: "person:old")
    let hidden = Person(id: "3", name: "H", isHidden: true, peopleID: "person:lena"), none = Person(id: "4", name: "Ada")
    let all = [one, two, hidden, none]
    #expect(book.linked(to: "person:lena", in: all) == [one, two])
    #expect(book.linked(to: "person:old", in: all) == [one, two])
    #expect(book.linked(to: "person:ada", in: all).isEmpty)
    // Without the names from People, only the same ID counts.
    #expect(PeopleBook().linked(to: "person:old", in: all) == [two])
}

@Test func namesAreSuggestedFromPeople() {
    #expect(book.entries(matching: "berg").map(\.id) == ["person:lena"])
    #expect(book.entries(matching: "magda").map(\.id) == ["person:lena"])
    #expect(book.entries(matching: "").count == 3)
    #expect(book.entries(like: Person(id: "1", name: "Mom", contact: ContactLink(id: "c", name: "Lena Berg"))) == [lena])
    #expect(book.entries(like: Person(id: "1", name: "")).isEmpty)
    // Nobody who's in the library already.
    let people = [Person(id: "1", name: "Leni", peopleID: "person:old"), Person(id: "2", name: "Ada")]
    #expect(book.newEntries(matching: "", people: people).isEmpty)
    #expect(book.newEntries(matching: "", people: []).count == 3)
}
