import GalleryModel
import SwiftUI

/// Some faces to give a name, or to check.
struct FaceQuestion: Identifiable {
    enum Kind {
        /// Who they are. The app may have an idea.
        case who(likely: EntityID?)
        /// Whether they're all this person, whose name the app gave them.
        case check(EntityID)
    }

    let id = UUID()
    var kind: Kind
    var faces: [FaceRef]
}

/// Asks once whether the app may look for faces.
struct FindPeopleCard: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find people in your photos?").font(.headline)
            Text(
                "LocalGallery looks for faces and puts together those that look alike. You say who they are. It happens on your devices, and what it learns about faces only syncs encrypted."
            )
            .font(.subheadline)
            .foregroundStyle(Design.ink2)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Find People") { library.send(.setFindsFaces(true)) }.buttonStyle(MainButtonStyle())
                Button("Not Now") { library.send(.setFindsFaces(false)) }.buttonStyle(SecondButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: 560, alignment: .leading)
        .card()
    }
}

/// Faces that look like one person, to ask who it is.
struct FaceGroupCard: View {
    @Environment(LibraryModel.self) private var library
    let group: FaceGroup

    var body: some View {
        Button {
            library.asking = FaceQuestion(kind: .who(likely: group.likely), faces: group.faces)
        } label: {
            FacePicture(face: group.faces.first ?? group.id, hasText: true)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(Words.photos(Set(group.faces.map(\.photo)).count)).font(.caption)
                    }
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "questionmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Design.ink, Design.accent)
                        .padding(8)
                        .accessibilityHidden(true)
                }
                .clipShape(.rect(cornerRadius: 14))
                .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        group.likely.flatMap { library.index.people[$0] }.map { "Is it \($0.name)?" } ?? "Who is this?"
    }
}

/// A square around one face.
struct FacePicture: View {
    @Environment(LibraryModel.self) private var library
    let face: FaceRef
    /// Whether a text covers its lower part.
    var hasText = false

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let photo = library.index.photos[face.photo] {
                    Portrait(photo: photo, face: photo.faces.first { $0.id == face.face }, hasText: hasText)
                } else {
                    Design.grouped
                }
            }
            .clipped()
    }
}

/// Names some faces at once, without those that the person takes out.
struct FacesSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let question: FaceQuestion
    @State private var without: Set<FaceRef> = []

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(
                            "If \(isOne ? "it’s" : "one of them is") somebody else, \(Self.verb) it to take it out."
                        )
                        .foregroundStyle(Design.ink2)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                            ForEach(question.faces, id: \.self) { face in button(face) }
                        }
                        answers(scroll)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Design.background)
            .navigationTitle(title)
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 520, height: 560)
        #endif
    }

    private func button(_ face: FaceRef) -> some View {
        let isIn = !without.contains(face)
        return Button {
            if isIn { without.insert(face) } else { without.remove(face) }
        } label: {
            FacePicture(face: face)
                .opacity(isIn ? 1 : 0.3)
                .overlay(alignment: .bottomTrailing) {
                    if isIn {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Design.ink, Design.accent)
                            .padding(4)
                    }
                }
                .clipShape(.rect(cornerRadius: 10))
                .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Face")
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }

    @ViewBuilder private func answers(_ scroll: ScrollViewProxy) -> some View {
        switch question.kind {
        case .who(let likely):
            if let person = likely.flatMap({ library.index.people[$0] }) {
                Button("Yes, It’s \(person.name)") { name(.known(person.id)) }
                    .buttonStyle(MainButtonStyle())
                    .disabled(picked.isEmpty)
            }
            VStack(alignment: .leading, spacing: 12) {
                PersonField(
                    prompt: "Name", isOpen: true, takesKeyboard: false, starts: { show(Self.field, scroll) }, pick: name
                )
                .textFieldStyle(.roundedBorder)
            }
            .id(Self.field)
            .disabled(picked.isEmpty)
            Button("I Don’t Know Them") {
                library.send(.removeFaces(picked))
                dismiss()
            }
            .buttonStyle(SecondButtonStyle())
            .disabled(picked.isEmpty)
        case .check(let person):
            Button(answer(title(of: person))) { confirm(person) }.buttonStyle(MainButtonStyle())
        }
    }

    private func answer(_ name: String) -> String {
        if picked.isEmpty { return isOne ? "No, It Isn’t \(name)" : "None of Them Is \(name)" }
        if !without.isEmpty { return "The Rest Is \(name)" }
        return isOne ? "Yes, It’s \(name)" : "They’re All \(name)"
    }

    private static let field = "name"

    /// Moves the name up once the keyboard is there, which would cover the
    /// people below it.
    private func show(_ part: String, _ scroll: ScrollViewProxy) {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation { scroll.scrollTo(part, anchor: .top) }
        }
    }

    private var isOne: Bool { question.faces.count == 1 }

    private var picked: [FaceRef] { question.faces.filter { !without.contains($0) } }

    private var title: String {
        switch question.kind {
        case .who(let likely): likely.map { "Is it \(title(of: $0))?" } ?? "Who is this?"
        case .check(let person): "Is it \(isOne ? "" : "always ")\(title(of: person))?"
        }
    }

    private func title(of person: EntityID) -> String { library.index.people[person]?.name ?? "this person" }

    private func name(_ choice: PersonChoice) {
        library.send(.nameFaces(picked, choice))
        dismiss()
    }

    /// Says yes to the faces that stayed, and no to the others.
    private func confirm(_ person: EntityID) {
        let picked = picked
        let without = without
        Task {
            for face in without { await library.perform(.unnameFace(face.photo, face: face.face)) }
            if !picked.isEmpty { await library.perform(.nameFaces(picked, .known(person))) }
        }
        dismiss()
    }

    #if os(macOS)
        private static let verb = "click"
    #else
        private static let verb = "tap"
    #endif
}

/// Over a person's photos: the faces that the app thinks are theirs.
struct GuessedFaces: View {
    @Environment(LibraryModel.self) private var library
    let person: EntityID

    var body: some View {
        let faces = library.index.guessesOfPerson[person] ?? []
        if !faces.isEmpty {
            let name = library.index.people[person]?.name ?? "them"
            HStack(spacing: 12) {
                Text("LocalGallery found \(name) on \(Words.photos(faces.count)).").foregroundStyle(Design.ink2)
                Spacer(minLength: 0)
                Button("Check") { library.asking = FaceQuestion(kind: .check(person), faces: faces) }
                    .buttonStyle(SecondButtonStyle())
            }
            .font(.callout)
            .padding(16)
        }
    }
}
