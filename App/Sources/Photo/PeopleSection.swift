import GalleryModel
import SwiftUI

/// Who is on a photo, in its details.
struct PeopleSection: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let markFaces: () -> Void

    var body: some View {
        Section("People") {
            ForEach(people) { person in
                HStack(spacing: 10) {
                    PersonPicture(person: person, photo: photo).frame(width: 32, height: 32)
                    let isGuess = photo.faces.contains { $0.person == person.id && $0.isGuess }
                    Text(person.name)
                        .foregroundStyle(isGuess ? Design.ink2 : Design.ink)
                        .accessibilityLabel(isGuess ? "\(person.name), recognized by LocalGallery" : person.name)
                    Spacer()
                    if isGuess {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Design.ink2)
                            .help(
                                "LocalGallery recognized them. Remove the name if it’s wrong, and it won’t come back."
                            )
                            .accessibilityHidden(true)
                    }
                    Button("Remove \(person.name)", systemImage: "xmark") {
                        library.send(.removePerson([photo.id], person.id))
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                .contextMenu { CoverButton(person: person, photo: photo) }
            }
            PersonField(prompt: "Add a person", without: photo.people) { library.send(.addPerson([photo.id], $0)) }
            if photo.canMarkFaces { Button("Name Faces on the Photo", action: markFaces).formButton() }
        }
    }

    private var people: [Person] { photo.people.compactMap { library.index.people[$0] }.filter { !$0.isHidden } }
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
/// the library, then others from the address book. Return takes the first.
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
    private var contacts: [Contact] {
        let room = name.isEmpty ? (isOpen ? 4 - people.count : 0) : 4
        return room > 0 ? Array(library.newContacts(matching: name).prefix(room)) : []
    }

    private var isKnown: Bool {
        people.contains { $0.isCalled(name) }
            || contacts.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    private static func new(_ contact: Contact) -> PersonChoice {
        .new(id: Person.newID(), name: contact.name, contact: contact.link)
    }

    private func submit() {
        guard !name.isEmpty else { return }
        choose(
            people.first.map { PersonChoice.known($0.id) } ?? contacts.first.map(Self.new)
                ?? .new(id: Person.newID(), name: name))
    }

    private func choose(_ choice: PersonChoice) {
        text = ""
        pick(choice)
    }
}
