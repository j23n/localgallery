import SwiftUI

/// Whether the app may suggest names from the address book.
struct ContactsSection: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let contacts = library.contacts
        Section {
            switch contacts.access {
            case .notAsked:
                Button("Suggest Names from Contacts…") { Task { await contacts.ask() } }.formButton()
            case .all: LabeledContent("Suggest names", value: "From your contacts")
            case .limited: LabeledContent("Suggest names", value: "From the contacts you allowed")
            case .denied: LabeledContent("Suggest names", value: "Not allowed")
            }
        } header: {
            Text("Contacts")
        } footer: {
            Text(
                "When you say who someone is, LocalGallery can suggest people from this device’s address book. It changes nothing there. Your library keeps the name of a contact that you choose, and syncs it encrypted. \(contacts.access == .notAsked ? "" : Self.howToAllow)"
            )
        }
        .task { await contacts.read() }
    }

    static var howToAllow: String {
        #if os(macOS)
            "You choose what it may see in System Settings > Privacy & Security > Contacts."
        #else
            "You choose what it may see in Settings > Privacy & Security > Contacts."
        #endif
    }
}
