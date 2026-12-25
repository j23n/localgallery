import GalleryModel
import Testing

private let lena = Contact(id: "1", name: "Lena Berg"), ada = Contact(id: "2", name: "Ada Lindqvist", nickname: "Lou")
private let book = ContactBook([lena, ada, Contact(id: "3", name: " ")])

@Test func aNameFindsContacts() {
    #expect(book.contacts(matching: "") == [ada, lena])
    // From the start of any word, or of the nickname.
    #expect(book.contacts(matching: "l") == [ada, lena])
    #expect(book.contacts(matching: " BÉR ") == [lena])
    #expect(book.contacts(matching: "lou") == [ada])
    #expect(book.contacts(matching: "erg").isEmpty)
    let max = Contact(id: "4", name: "Max"), maxi = Contact(id: "5", name: "Ada Max")
    #expect(ContactBook([maxi, max]).contacts(matching: "max") == [max, maxi])
}

@Test func aLinkFindsItsContactOnOtherDevices() {
    // The contact has another ID there, or another name here.
    #expect(book.contact(for: ContactLink(id: "elsewhere", name: "lena berg")) == lena)
    #expect(book.contact(for: ContactLink(id: "1", name: "Lena Meyer")) == lena)
    #expect(book.contact(for: ContactLink(id: "elsewhere", name: "Lena")) == nil)
    // Nobody knows which one of two it is.
    let two = ContactBook([lena, Contact(id: "9", name: "Lena Berg")])
    #expect(two.contact(for: ContactLink(id: "elsewhere", name: "Lena Berg")) == nil)
    #expect(two.contact(for: ContactLink(id: "9", name: "Lena Berg"))?.id == "9")
}

@Test func contactsInTheLibraryAreNotNew() {
    func new(_ people: Person...) -> [Contact] { book.newContacts(matching: "", people: people) }
    #expect(new() == [ada, lena])
    #expect(new(Person(id: "person:a", name: "Mom", contact: lena.link)) == [ada])
    #expect(new(Person(id: "person:a", name: "lena berg")) == [ada])
    // Someone else with the same name is still new.
    let other = ContactLink(id: "9", name: "Someone")
    #expect(new(Person(id: "person:a", name: "Lena Berg", contact: other)) == [ada, lena])
}

@Test func aPersonIsFoundByTheirContactsName() {
    let person = Person(id: "person:a", name: "Mom", contact: lena.link)
    #expect(person.isCalled("mom") && person.isCalled(" Lena Berg "))
    #expect(person.isName(for: "ber") && !person.isName(for: "ada") && !person.isName(for: " "))
}
