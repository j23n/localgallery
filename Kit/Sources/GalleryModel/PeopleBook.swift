import Foundation

/// Someone in the People app, as it says in its file for this app.
public struct PeopleEntry: Identifiable, Hashable, Codable, Sendable {
    /// The same on all devices.
    public let id: String
    /// The IDs of those who became part of this one.
    public var joined: [String]
    public var name: String
    /// What their contacts are called in the address book.
    public var contactNames: [String]

    public init(id: String, joined: [String] = [], name: String, contactNames: [String] = []) {
        self.id = id
        self.joined = joined
        self.name = name
        self.contactNames = contactNames
    }

    private var names: [String] { [name] + contactNames }

    fileprivate func isCalled(_ text: String) -> Bool { names.contains { $0.nameKey == text.nameKey } }
    fileprivate func isName(for text: String) -> Bool { names.contains { $0.isName(for: text) } }
}

/// Everyone in the People app.
public struct PeopleBook: Sendable {
    /// Sorted by name.
    public let entries: [PeopleEntry]
    /// Also by the IDs of those who became part of someone.
    private let ids: [String: PeopleEntry]

    /// Leaves out people without a name.
    public init(_ entries: [PeopleEntry] = []) {
        self.entries = entries.filter { !$0.name.nameKey.isEmpty }.sorted {
            let order = $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive])
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        // Someone's own ID counts more than one that they took over.
        ids = Dictionary(
            self.entries.map { ($0.id, $0) } + self.entries.flatMap { entry in entry.joined.map { ($0, entry) } },
            uniquingKeysWith: { first, _ in first })
    }

    /// Who has this ID now. Nil when they aren't here, which may only mean that
    /// People doesn't have them on this device yet.
    public func entry(for id: String) -> PeopleEntry? { ids[id] }

    /// Who a person in the library is.
    public func entry(of person: Person) -> PeopleEntry? { person.peopleID.flatMap(entry) }

    /// The people in the library who are linked to someone. More than one when
    /// People joined two, or two were linked to the same. Leaves out hidden ones.
    public func linked(to id: String, in people: [Person]) -> [Person] {
        func current(_ id: String) -> String { entry(for: id)?.id ?? id }
        let id = current(id)
        return people.filter { !$0.isHidden && $0.peopleID.map(current) == id }
    }

    /// Those that a name may mean while someone types it, or all for nothing.
    /// One with exactly this name comes first.
    public func entries(matching text: String) -> [PeopleEntry] {
        guard !text.nameKey.isEmpty else { return entries }
        let found = entries.filter { $0.isName(for: text) }
        return found.filter { $0.isCalled(text) } + found.filter { !$0.isCalled(text) }
    }

    /// Those that a person in the library may be, by their name there or in the
    /// address book.
    public func entries(like person: Person) -> [PeopleEntry] {
        let found = [person.name, person.contact?.name].compactMap(\.self).filter { !$0.nameKey.isEmpty }
            .flatMap(entries(matching:))
        var seen: Set<String> = []
        return found.filter { seen.insert($0.id).inserted }
    }

    /// Those of them that aren't in the library yet: nobody is linked to them,
    /// or has their name without a link.
    public func newEntries(matching text: String, people: [Person]) -> [PeopleEntry] {
        let linked = Set(people.compactMap { entry(of: $0)?.id })
        let known = Set(people.filter { $0.peopleID == nil }.map(\.name.nameKey))
        return entries(matching: text).filter { !linked.contains($0.id) && !known.contains($0.name.nameKey) }
    }
}
