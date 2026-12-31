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
            if contacts.access == .limited || contacts.access == .denied { Text(Self.howToAllow) }
        }
        .task { await contacts.read() }
    }

    static var howToAllow: String {
        #if os(macOS)
            "Change this in System Settings > Privacy & Security > Contacts."
        #else
            "Change this in Settings > Privacy & Security > Contacts."
        #endif
    }
}
