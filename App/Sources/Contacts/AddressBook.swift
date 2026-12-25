import Contacts
import Foundation
import GalleryModel
import GallerySample

/// How much of the address book the app may see.
enum ContactAccess: Sendable {
    /// The person wasn't asked yet.
    case notAsked
    case all
    /// Only the contacts that the person picked, on an iPhone or iPad.
    case limited
    case denied
}

/// Where the contacts come from. The app only reads them.
protocol AddressBook: Sendable {
    var access: ContactAccess { get }
    /// Has the system ask the person. It does that only once.
    func ask() async
    func contacts() async throws -> [Contact]
    /// The contact's small picture, if there's one.
    func picture(of id: Contact.ID) async -> Data?
    /// The whole contact, to show its card.
    @MainActor func card(of id: Contact.ID, for keys: any CNKeyDescriptor) -> CNContact?
    /// Says that a contact changed, or came or went.
    func changes() -> AsyncStream<Void>
}

/// The address book of this device.
struct SystemAddressBook: AddressBook {
    var access: ContactAccess {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .notDetermined: return .notAsked
        case .authorized: return .all
        case .denied, .restricted: return .denied
        #if os(iOS)
            case .limited: return .limited
        #endif
        @unknown default: return .denied
        }
    }

    func ask() async { _ = try? await CNContactStore().requestAccess(for: .contacts) }

    @concurrent func contacts() async throws -> [Contact] {
        let request = CNContactFetchRequest(keysToFetch: [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactNicknameKey as any CNKeyDescriptor, CNContactTypeKey as any CNKeyDescriptor,
        ])
        var contacts: [Contact] = []
        try CNContactStore().enumerateContacts(with: request) { contact, _ in
            guard contact.contactType == .person,
                let name = CNContactFormatter.string(from: contact, style: .fullName)
            else { return }
            contacts.append(Contact(id: contact.identifier, name: name, nickname: contact.nickname))
        }
        return contacts
    }

    @concurrent func picture(of id: Contact.ID) async -> Data? {
        let keys = [CNContactThumbnailImageDataKey as any CNKeyDescriptor]
        return try? CNContactStore().unifiedContact(withIdentifier: id, keysToFetch: keys).thumbnailImageData
    }

    @MainActor func card(of id: Contact.ID, for keys: any CNKeyDescriptor) -> CNContact? {
        try? CNContactStore().unifiedContact(withIdentifier: id, keysToFetch: [keys])
    }

    func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                // The system tells only an app that has a store.
                let store = CNContactStore()
                for await _ in NotificationCenter.default.notifications(named: .CNContactStoreDidChange).map({ _ in }) {
                    continuation.yield()
                }
                withExtendedLifetime(store) {}
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Made-up contacts for the sample library, so that it never shows real ones.
struct SampleAddressBook: AddressBook {
    var access = ContactAccess.all

    func ask() async {}
    func contacts() async throws -> [Contact] { SampleContacts.all }
    func picture(of id: Contact.ID) async -> Data? { nil }

    @MainActor func card(of id: Contact.ID, for keys: any CNKeyDescriptor) -> CNContact? {
        guard let contact = SampleContacts.all.first(where: { $0.id == id }) else { return nil }
        let words = contact.name.split(separator: " ").map(String.init)
        let card = CNMutableContact()
        card.givenName = words.first ?? ""
        card.familyName = words.dropFirst().joined(separator: " ")
        card.nickname = contact.nickname
        return card
    }

    func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
}
