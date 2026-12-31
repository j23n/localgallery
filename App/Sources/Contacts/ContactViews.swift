import Contacts
import ContactsUI
import GalleryModel
import SwiftUI

/// A contact's picture, or the first letters of their name.
struct ContactPicture: View {
    @Environment(LibraryModel.self) private var library
    let contact: Contact
    @State private var data: Data?

    var body: some View {
        Circle()
            .fill(Design.soft)
            .overlay {
                if let picture {
                    picture.resizable().scaledToFill()
                } else {
                    Initials(name: contact.name)
                }
            }
            .clipShape(.circle)
            .accessibilityHidden(true)
            .task(id: contact.id) { data = await library.contacts.source.picture(of: contact.id) }
    }

    private var picture: Image? {
        #if os(macOS)
            data.flatMap(NSImage.init(data:)).map(Image.init(nsImage:))
        #else
            data.flatMap(UIImage.init(data:)).map(Image.init(uiImage:))
        #endif
    }
}

/// The first letters of a name.
struct Initials: View {
    let name: String

    var body: some View {
        let words = name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map(String.init) }
        Text(letters.joined()).font(.caption2.weight(.semibold)).foregroundStyle(Design.ink2)
    }
}

/// A contact to choose, with a text at the end of the row.
struct ContactRow: View {
    let contact: Contact
    let note: String
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                ContactPicture(contact: contact).frame(width: 28, height: 28)
                Text(contact.name)
                Spacer()
                Text(note).font(.caption).foregroundStyle(Design.ink2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// What a person's menu has about their contact.
struct ContactActions: View {
    @Environment(LibraryModel.self) private var library
    let person: Person

    var body: some View {
        if let link = person.contact {
            Menu("Contact: \(link.name)", systemImage: "person.crop.circle") {
                if let contact = library.contacts.contact(of: person) {
                    Button("Show Contact", systemImage: "person.text.rectangle") { library.showingContact = contact }
                }
                Button("Link to Another Contact…", systemImage: "link") { library.linking = person }
                Button("Remove Link", systemImage: "xmark") { library.send(.setPersonContact(person.id, nil)) }
            }
        } else {
            Button("Link to Contact…", systemImage: "person.crop.circle.badge.plus") { library.linking = person }
        }
    }
}

/// Picks the contact that a person in the library is.
struct LinkContactSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Group {
                switch library.contacts.access {
                case .all, .limited: list
                case .denied:
                    ContentUnavailableView(
                        "Pellicola can’t see your contacts", systemImage: "person.crop.circle",
                        description: Text(ContactsSection.howToAllow))
                case .notAsked: ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Design.background)
            .navigationTitle("Who is \(person.name)?")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 440, height: 520)
        #endif
        .task { await library.contacts.ask() }
    }

    private var list: some View {
        let book = library.contacts.book
        let likely = text.isEmpty ? book.contacts(matching: person.name) : []
        let others = book.contacts(matching: text).filter { !likely.contains($0) }
        let linked = linked
        return List {
            TextField("Search", text: $text, prompt: Text("Search your contacts"))
                .labelsHidden()
                .autocorrectionDisabled()
            if !likely.isEmpty { Section("With this name") { rows(likely, linked) } }
            Section(likely.isEmpty ? "Contacts" : "Others") { rows(others, linked) }
            if library.contacts.access == .limited {
                Text("Only the contacts that you allowed are here. \(ContactsSection.howToAllow)")
                    .font(.footnote)
                    .foregroundStyle(Design.ink2)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func rows(_ contacts: [Contact], _ linked: [Contact.ID: String]) -> some View {
        ForEach(contacts) { contact in
            ContactRow(contact: contact, note: linked[contact.id] ?? "") {
                library.send(.setPersonContact(person.id, contact.link))
                dismiss()
            }
        }
    }

    /// Who the contacts are in the library.
    private var linked: [Contact.ID: String] {
        let pairs = library.state.people.compactMap { person in
            library.contacts.contact(of: person).map { ($0.id, person.name) }
        }
        return Dictionary(pairs, uniquingKeysWith: { "\($0), \($1)" })
    }
}

/// A contact's card, as the Contacts app shows it.
struct ContactSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let contact: Contact

    var body: some View {
        NavigationStack {
            Group {
                let keys = CNContactViewController.descriptorForRequiredKeys()
                if let card = library.contacts.source.card(of: contact.id, for: keys) {
                    ContactCard(contact: card).ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView("This contact isn’t here anymore", systemImage: "person.crop.circle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
            .frame(width: 440, height: 520)
        #endif
    }
}

#if os(macOS)
    private struct ContactCard: NSViewControllerRepresentable {
        let contact: CNContact

        func makeNSViewController(context: Context) -> CNContactViewController {
            let controller = CNContactViewController()
            controller.contact = contact
            return controller
        }

        func updateNSViewController(_ controller: CNContactViewController, context: Context) {}
    }
#else
    private struct ContactCard: UIViewControllerRepresentable {
        let contact: CNContact

        func makeUIViewController(context: Context) -> CNContactViewController {
            let controller = CNContactViewController(for: contact)
            // The app only reads the address book.
            controller.allowsEditing = false
            return controller
        }

        func updateUIViewController(_ controller: CNContactViewController, context: Context) {}
    }
#endif
