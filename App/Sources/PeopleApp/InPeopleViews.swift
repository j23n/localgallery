import GalleryModel
import SwiftUI

extension PeopleEntry {
    /// Opens their page in the People app.
    var page: URL? {
        var parts = URLComponents()
        parts.scheme = "com.j23n.people"
        parts.host = "person"
        parts.queryItems = [URLQueryItem(name: "id", value: id)]
        return parts.url
    }

    /// What their contacts are called, where that says more than the name.
    var otherNames: String {
        contactNames.filter { $0.compare(name, options: .caseInsensitive) != .orderedSame }.joined(separator: ", ")
    }
}

/// Someone in the People app to choose, with a text at the end of the row.
struct InPeopleRow: View {
    let entry: PeopleEntry
    let note: String
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Design.soft)
                    .overlay { Initials(name: entry.name) }
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name)
                    if !entry.otherNames.isEmpty {
                        Text(entry.otherNames).font(.caption).foregroundStyle(Design.ink2)
                    }
                }
                Spacer()
                Text(note).font(.caption).foregroundStyle(Design.ink2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// What a person's menu has about the People app.
struct InPeopleActions: View {
    private static let symbol = "person.crop.square.filled.and.at.rectangle"

    @Environment(LibraryModel.self) private var library
    let person: Person

    var body: some View {
        if library.inPeople.isOn {
            if person.peopleID != nil {
                let entry = library.inPeople.book.entry(of: person)
                Menu(entry.map { "People App: \($0.name)" } ?? "People App", systemImage: Self.symbol) {
                    if let page = entry?.page {
                        Link(destination: page) { Label("Show in the People App", systemImage: "arrow.up.forward.app") }
                    }
                    Button("Link to Someone Else There…", systemImage: "link") { library.linkingInPeople = person }
                    Button("Remove Link", systemImage: "xmark") { library.send(.setPersonPeopleID(person.id, nil)) }
                }
            } else {
                Button("Link to the People App…", systemImage: Self.symbol) {
                    library.linkingInPeople = person
                }
            }
        }
    }
}

/// Picks who a person in the library is in the People app.
struct LinkInPeopleSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Group {
                if library.inPeople.book.entries.isEmpty {
                    ContentUnavailableView(
                        "Nobody from the People app is here", systemImage: "person.2",
                        description: Text(library.inPeople.failure ?? InPeopleSection.howToShare))
                } else {
                    list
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
        .task { await library.inPeople.read() }
    }

    private var list: some View {
        let book = library.inPeople.book
        let likely = text.isEmpty ? book.entries(like: person) : []
        let others = book.entries(matching: text).filter { !likely.contains($0) }
        let linked = linked
        return List {
            TextField("Search", text: $text, prompt: Text("Search the People app"))
                .labelsHidden()
                .autocorrectionDisabled()
            if !likely.isEmpty { Section("With this name") { rows(likely, linked) } }
            Section(likely.isEmpty ? "In the People app" : "Others") { rows(others, linked) }
        }
        .scrollContentBackground(.hidden)
    }

    /// Two people can have one name, so each row can show who it is.
    private func rows(_ entries: [PeopleEntry], _ linked: [PeopleEntry.ID: String]) -> some View {
        ForEach(entries) { entry in
            HStack(spacing: 10) {
                InPeopleRow(entry: entry, note: linked[entry.id] ?? "") {
                    library.send(.setPersonPeopleID(person.id, entry.id))
                    dismiss()
                }
                if let page = entry.page {
                    Link(destination: page) {
                        Label("Show \(entry.name) in the People app", systemImage: "arrow.up.forward.app")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Show in the People app")
                }
            }
        }
    }

    /// Who they are in the library.
    private var linked: [PeopleEntry.ID: String] {
        let pairs = library.state.people.compactMap { person in
            library.inPeople.book.entry(of: person).map { ($0.id, person.name) }
        }
        return Dictionary(pairs, uniquingKeysWith: { "\($0), \($1)" })
    }
}

/// Asks who a link from the People app means, when several people in the
/// library are linked to the same one there.
struct WhoIsMeant: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    func body(content: Content) -> some View {
        content.alert(
            "Whose photos?",
            isPresented: Binding {
                !library.whoIsMeant.isEmpty
            } set: {
                if !$0 { library.whoIsMeant = [] }
            }
        ) {
            ForEach(library.whoIsMeant) { person in
                Button("\(person.name), \(Words.photos(library.index.photosOfPerson[person.id]?.count ?? 0))") {
                    app.link = .photos(of: person.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They’re all linked to the same person in the People app.")
        }
    }
}

/// Whether people here are linked to the People app.
struct InPeopleSection: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let model = library.inPeople
        Section {
            Toggle(
                "Link people to the People app",
                isOn: Binding {
                    model.isOn
                } set: { isOn in
                    Task { if isOn { await model.turnOn() } else { await model.turnOff() } }
                }
            )
            if model.isOn, model.isShared == false {
                Label(Self.howToShare, systemImage: "exclamationmark.triangle").font(.subheadline)
            } else if model.isOn, model.isShared == true {
                LabeledContent("Names from there", value: model.book.entries.count.formatted())
                LabeledContent("Pictures of people", value: model.sharesPortraits ? "Shared with People" : "Not shared")
            }
            if let failure = model.failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline)
            }
        } header: {
            Text("The People app")
        } footer: {
            Text(
                "Pellicola suggests names from the People app on this device, and you can link someone to who they are there. People then shows how many photos you have of them, and opens them here. If you turn on pictures there, it also gets a small picture of each one’s face. It gets no whole photos, and learns nothing about people who are hidden or not linked. Your library keeps only the links, and syncs them encrypted."
            )
        }
        .task { await model.finish() }
    }

    static let howToShare = "Turn on sharing with Pellicola in the People app’s settings, and open it once on this device."
}
