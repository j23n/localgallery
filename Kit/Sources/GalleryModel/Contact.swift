import Foundation

/// Someone in this device's address book.
public struct Contact: Identifiable, Hashable, Sendable {
    /// Another device has the same contact under another ID.
    public let id: String
    /// The whole name.
    public var name: String
    public var nickname: String

    public init(id: String, name: String, nickname: String = "") {
        self.id = id
        self.name = name
        self.nickname = nickname
    }

    /// What a person in the library keeps of it.
    public var link: ContactLink { ContactLink(id: id, name: name) }
}

/// Which contact a person in the library is.
public struct ContactLink: Hashable, Codable, Sendable {
    /// The contact's ID on the device where it was linked. The others go by the name.
    public var id: String
    /// The contact's name when it was linked.
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The contacts that the app may see on this device.
public struct ContactBook: Sendable {
    /// Sorted by name.
    public let contacts: [Contact]
    private let ids: [String: Contact]
    private let names: [String: [Contact]]

    /// Leaves out contacts without a name.
    public init(_ contacts: [Contact] = []) {
        self.contacts = contacts.filter { !$0.name.nameKey.isEmpty }.sorted {
            let order = $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive])
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        ids = Dictionary(self.contacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        names = Dictionary(grouping: self.contacts, by: \.name.nameKey)
    }

    /// The contact that a link means on this device. Nil when it isn't here,
    /// or when several contacts have its name.
    public func contact(for link: ContactLink) -> Contact? {
        if let contact = ids[link.id] { return contact }
        let same = names[link.name.nameKey] ?? []
        return same.count == 1 ? same[0] : nil
    }

    /// The contacts that a name may mean while someone types it, or all for
    /// nothing. One with exactly this name comes first.
    public func contacts(matching text: String) -> [Contact] {
        let key = text.nameKey
        guard !key.isEmpty else { return contacts }
        let found = contacts.filter { $0.name.isName(for: text) || $0.nickname.isName(for: text) }
        return found.filter { $0.name.nameKey == key } + found.filter { $0.name.nameKey != key }
    }

    /// Those of them that aren't in the library yet: nobody is linked to them,
    /// or has their name without a link.
    public func newContacts(matching text: String, people: [Person]) -> [Contact] {
        let linked = Set(people.compactMap { $0.contact.flatMap(contact) }.map(\.id))
        let known = Set(people.filter { $0.contact == nil }.map(\.name.nameKey))
        return contacts(matching: text).filter { !linked.contains($0.id) && !known.contains($0.name.nameKey) }
    }
}

extension Person {
    /// Whether this is exactly their name, in the library or in the address book.
    public func isCalled(_ text: String) -> Bool {
        let key = text.nameKey
        return name.nameKey == key || contact?.name.nameKey == key
    }

    /// Whether someone who types this may mean them.
    public func isName(for text: String) -> Bool {
        name.isName(for: text) || contact?.name.isName(for: text) == true
    }
}

extension String {
    /// The same for two names that differ only in case or in the spaces around them.
    var nameKey: String { trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Whether the name, or a later word in it, starts with a text.
    func isName(for text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return !text.isEmpty
            && (range(of: text, options: words.union(.anchored)) != nil || range(of: " " + text, options: words) != nil)
    }
}
