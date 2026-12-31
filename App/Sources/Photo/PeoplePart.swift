import GalleryModel
import SwiftUI

/// Who is on a photo, in its details.
struct PeoplePart: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let markFaces: () -> Void
    let open: (Route) -> Void
    @State private var isAdding = Launch.addsPerson
    /// What a name may be wider than its face.
    private static let room: CGFloat = 14

    var body: some View {
        DetailsPart(title: "People") {
            AddButton("Add a Person") { isAdding = true }
                .popover(isPresented: $isAdding) { sheet }
        } content: {
            if !people.isEmpty {
                Flow(spacing: 8) { ForEach(people, content: face) }
                    // Brings the first face in line with the heading.
                    .padding(.leading, -Self.room / 2)
            }
            let unnamed = photo.unnamedFaces
            if photo.canMarkFaces, unnamed > 0 {
                Button(unnamed == 1 ? "Name 1 Face" : "Name \(unnamed) Faces", action: markFaces)
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(Design.accentText)
            }
        }
    }

    private var people: [Person] { photo.people.compactMap { library.index.people[$0] }.filter { !$0.isHidden } }

    private var sheet: some View {
        NamingSheet(title: "Add a Person", without: photo.people) {
            library.send(.addPerson([photo.id], $0))
            isAdding = false
        } more: {
            if photo.canMarkFaces {
                Button("Show the Faces on the Photo", systemImage: "person.crop.square") {
                    isAdding = false
                    markFaces()
                }
            }
        }
    }

    private func face(_ person: Person) -> some View {
        let guesses = photo.guesses(of: person.id)
        return Menu {
            if !guesses.isEmpty {
                Button("Yes, This Is \(person.name)", systemImage: "checkmark") {
                    library.send(.checkFaces(person.id, are: guesses, areNot: []))
                }
            }
            Button("Show Photos of \(person.name)", systemImage: "photo.on.rectangle") { open(.person(person.id)) }
            CoverButton(person: person, photo: photo)
            Button(
                guesses.isEmpty ? "Remove \(person.name)" : "Not \(person.name)",
                systemImage: "person.crop.circle.badge.xmark", role: .destructive
            ) { library.send(.removePerson([photo.id], person.id)) }
        } label: {
            VStack(spacing: 5) {
                PersonPicture(person: person, photo: photo)
                    .frame(width: DetailsStyle.face, height: DetailsStyle.face)
                    .overlay(alignment: .bottomTrailing) { if !guesses.isEmpty { mark } }
                Text(person.name)
                    .font(.callout)
                    .foregroundStyle(guesses.isEmpty ? Design.ink : Design.ink2)
                    .lineLimit(1)
            }
            .frame(width: DetailsStyle.face + Self.room)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(guesses.isEmpty ? person.name : "\(person.name), recognized by Pellicola")
    }

    /// Says that the app recognized the person, and nobody has confirmed it.
    private var mark: some View {
        Image(systemName: "sparkles")
            .font(.caption)
            .foregroundStyle(Design.accentText)
            .padding(4)
            .background(Design.background, in: .circle)
            .offset(x: 3, y: 1)
    }
}

extension Photo {
    /// The faces that the app gave this person's name, and nobody has confirmed.
    func guesses(of person: EntityID) -> [FaceRef] {
        faces.filter { $0.isGuess && $0.person == person }.map { FaceRef(photo: id, face: $0.id) }
    }

    var unnamedFaces: Int { faces.count { $0.person == nil } }
}

/// Shows a person with this photo in the list of people.
struct CoverButton: View {
    @Environment(LibraryModel.self) private var library
    let person: Person
    let photo: Photo

    var body: some View {
        Button("Use as Picture of \(person.name)", systemImage: "person.crop.square") {
            library.send(.setPersonCover(person.id, photo.id))
        }
        .disabled(person.cover == photo.id)
    }
}

/// A field for a name, with the people it may mean below it: first those in
/// the library, then others from the People app and the address book. Return
/// takes the first.
struct PersonField: View {
    @Environment(LibraryModel.self) private var library
    let prompt: String
    /// People who make no sense here.
    var without: [EntityID] = []
    /// Starts with the people in the most photos, and ready to type.
    var isOpen = false
    /// Whether an open one gets the keyboard right away.
    var takesKeyboard = true
    /// Called when the person begins to type.
    var starts: () -> Void = {}
    let pick: (PersonChoice) -> Void
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        TextField(prompt, text: $text, prompt: Text(prompt))
            .labelsHidden()
            .autocorrectionDisabled()
            .focused($isTyping)
            .onSubmit(submit)
            .onAppear {
                if isOpen, takesKeyboard { isTyping = true }
                if isOpen, text.isEmpty { text = Launch.typed }
            }
            .onChange(of: isTyping) { if isTyping { starts() } }
        ForEach(people) { person in
            Button {
                choose(.known(person.id))
            } label: {
                HStack(spacing: 10) {
                    PersonPicture(person: person).frame(width: 28, height: 28)
                    Text(person.name)
                    Spacer()
                    Text(Words.photos(library.index.photosOfPerson[person.id]?.count ?? 0))
                        .font(.caption)
                        .foregroundStyle(Design.ink2)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        ForEach(inPeople) { entry in
            InPeopleRow(entry: entry, note: "From the People app") { choose(Self.new(entry)) }
        }
        ForEach(contacts) { contact in
            ContactRow(contact: contact, note: "From Contacts") { choose(Self.new(contact)) }
        }
        if library.contacts.access == .notAsked, isOpen || !name.isEmpty {
            Button("Suggest Names from Contacts…", systemImage: "person.crop.circle.badge.plus") {
                Task { await library.contacts.ask() }
            }
            .buttonStyle(.borderless)
        }
        if !name.isEmpty, !isKnown {
            Button("New Person “\(name)”", systemImage: "plus") { choose(.new(id: Person.newID(), name: name)) }
                .buttonStyle(.borderless)
        }
    }

    private var name: String { text.trimmingCharacters(in: .whitespaces) }

    private var people: [Person] {
        name.isEmpty && !isOpen ? [] : Array(library.people(matching: name, without: without).prefix(4))
    }

    /// Without a text, they only fill up a short list.
    private var inPeople: [PeopleEntry] {
        let room = name.isEmpty ? (isOpen ? 4 - people.count : 0) : 4
        return room > 0 ? Array(library.newInPeople(matching: name).prefix(room)) : []
    }

    private var contacts: [Contact] {
        let room = name.isEmpty ? (isOpen ? 4 - people.count - inPeople.count : 0) : 4
        return room > 0 ? Array(library.newContacts(matching: name).prefix(room)) : []
    }

    private var isKnown: Bool {
        people.contains { $0.isCalled(name) }
            || inPeople.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
            || contacts.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    private static func new(_ contact: Contact) -> PersonChoice {
        .new(id: Person.newID(), name: contact.name, contact: contact.link)
    }

    private static func new(_ entry: PeopleEntry) -> PersonChoice {
        .new(id: Person.newID(), name: entry.name, peopleID: entry.id)
    }

    private func submit() {
        guard !name.isEmpty else { return }
        choose(
            people.first.map { PersonChoice.known($0.id) } ?? inPeople.first.map(Self.new) ?? contacts.first.map(Self.new)
                ?? .new(id: Person.newID(), name: name))
    }

    private func choose(_ choice: PersonChoice) {
        text = ""
        pick(choice)
    }
}
