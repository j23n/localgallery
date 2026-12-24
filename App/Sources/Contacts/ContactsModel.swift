import Foundation
import GalleryModel
import Observation

/// The contacts for the screens. They stay in memory; the library keeps only
/// the links that the person makes.
@MainActor @Observable
final class ContactsModel {
    private(set) var access: ContactAccess
    private(set) var book = ContactBook()
    @ObservationIgnored let source: any AddressBook

    init(_ source: any AddressBook) {
        self.source = source
        access = source.access
    }

    /// Reads the contacts, and again when they change, until the task ends.
    func follow() async {
        let changes = source.changes()
        await read()
        for await _ in changes { await read() }
    }

    /// Asks for access, unless the person was asked before.
    func ask() async {
        guard source.access == .notAsked else { return await read() }
        await source.ask()
        await read()
    }

    /// The person can change the access in the system's settings at any time.
    func read() async {
        access = source.access
        switch access {
        case .all, .limited:
            // What's here stays when the address book can't be read right now.
            if let contacts = try? await source.contacts() { book = ContactBook(contacts) }
        case .notAsked, .denied: book = ContactBook()
        }
    }

    /// The person's contact, if it's on this device.
    func contact(of person: Person) -> Contact? { person.contact.flatMap(book.contact) }
}
