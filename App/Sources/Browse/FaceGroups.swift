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
    /// The face whose whole photo shows.
    @State private var shown: FaceRef?
    @State private var isNaming = !Launch.typed.isEmpty

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(
                        "If \(isOne ? "it’s" : "one of them is") somebody else, \(Self.verb) it to take it out. \(Self.showing)"
                    )
                    .foregroundStyle(Design.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                        ForEach(question.faces, id: \.self) { face in
                            FaceTile(face: face, isIn: !without.contains(face)) {
                                toggle(face)
                            } show: {
                                shown = face
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // In reach however many faces there are.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    VStack(alignment: .leading, spacing: 12) { answers }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Design.background)
            }
            .overlay {
                if let shown {
                    FacePhotoScreen(faces: question.faces, face: shown, isIn: !without.contains(shown)) {
                        self.shown = $0
                    } toggle: {
                        toggle(shown)
                    }
                }
            }
            .background(Design.background)
            .navigationTitle(title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Escape closes the photo first.
                    Button("Cancel") { dismiss() }.disabled(shown != nil)
                }
            }
        }
        .foregroundStyle(Design.ink)
        .task { await library.faces.prepare(parts) }
        #if os(macOS)
            .frame(width: 620, height: 640)
        #endif
    }

    @ViewBuilder private var answers: some View {
        switch question.kind {
        case .who(let likely):
            let person = likely.flatMap { library.index.people[$0] }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { quickAnswers(person) }
                VStack(alignment: .leading, spacing: 10) { quickAnswers(person) }
            }
            .disabled(picked.isEmpty)
            PersonField(
                prompt: person == nil ? "Name" : "Another name", isOpen: isNaming || question.faces.count <= 12,
                takesKeyboard: false, starts: { isNaming = true }, pick: name
            )
            .textFieldStyle(.roundedBorder)
            .disabled(picked.isEmpty)
        case .check(let person):
            Button(answer(title(of: person))) { confirm(person) }.buttonStyle(MainButtonStyle())
        }
    }

    @ViewBuilder private func quickAnswers(_ person: Person?) -> some View {
        if let person {
            Button("Yes, It’s \(person.name)") { name(.known(person.id)) }.buttonStyle(MainButtonStyle())
        }
        Button("I Don’t Know Them") {
            library.send(.removeFaces(picked))
            dismiss()
        }
        .buttonStyle(SecondButtonStyle())
    }

    private func answer(_ name: String) -> String {
        if picked.isEmpty { return isOne ? "No, It Isn’t \(name)" : "None of Them Is \(name)" }
        if !without.isEmpty { return "The Rest Is \(name)" }
        return isOne ? "Yes, It’s \(name)" : "They’re All \(name)"
    }

    private var isOne: Bool { question.faces.count == 1 }

    private var picked: [FaceRef] { question.faces.filter { !without.contains($0) } }

    private var parts: [FacePart] {
        question.faces.compactMap { face in
            library.index.photos[face.photo].flatMap { photo in
                photo.faces.first { $0.id == face.face }.flatMap { FacePart(ready: photo, $0) }
            }
        }
    }

    private var title: String {
        switch question.kind {
        case .who(let likely): likely.map { "Is it \(title(of: $0))?" } ?? "Who is this?"
        case .check(let person): "Is it \(isOne ? "" : "always ")\(title(of: person))?"
        }
    }

    private func title(of person: EntityID) -> String { library.index.people[person]?.name ?? "this person" }

    private func toggle(_ face: FaceRef) {
        if without.contains(face) { without.remove(face) } else { without.insert(face) }
    }

    private func name(_ choice: PersonChoice) {
        library.send(.nameFaces(picked, choice))
        dismiss()
    }

    /// Says yes to the faces that stayed, and no to the others.
    private func confirm(_ person: EntityID) {
        library.send(.checkFaces(person, are: picked, areNot: Array(without)))
        dismiss()
    }

    #if os(macOS)
        private static let verb = "click"
        private static let showing = "The button in its corner shows the whole photo."
    #else
        private static let verb = "tap"
        private static let showing = "Hold it to see the whole photo."
    #endif
}

/// One of the faces to name. A click takes it out or puts it back.
private struct FaceTile: View {
    @Environment(LibraryModel.self) private var library
    let face: FaceRef
    let isIn: Bool
    let toggle: () -> Void
    let show: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: toggle) {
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
        .accessibilityAction(named: "Show Photo", show)
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button("Show Photo", systemImage: "arrow.up.left.and.arrow.down.right", action: show)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(.black.opacity(0.55), in: .circle)
                    .contentShape(.circle)
                    .padding(3)
                    .help("Show the whole photo")
                    .accessibilityHidden(true)
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Show Photo", systemImage: "photo", action: show)
            Button(isIn ? "Take Out" : "Put Back", systemImage: isIn ? "minus.circle" : "plus.circle", action: toggle)
        } preview: {
            // It's in a window of its own, without the sheet's environment.
            let aspect = library.index.photos[face.photo]?.frame?.aspect ?? 1
            let width = min(340, 460 * aspect)
            FacePhoto(face: face).frame(width: width, height: width / aspect).environment(library)
        }
    }
}

/// The whole photo that a face is on, with a box around the face.
private struct FacePhoto: View {
    @Environment(LibraryModel.self) private var library
    let face: FaceRef

    var body: some View {
        if let photo = library.index.photos[face.photo] {
            let area = photo.faces.first { $0.id == face.face }.flatMap { photo.frame?.shown($0.area) }
            Color.clear
                .aspectRatio(photo.frame?.aspect ?? 1, contentMode: .fit)
                .overlay {
                    PictureView(key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
                }
                .overlay {
                    if let area {
                        GeometryReader { space in
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(.white, lineWidth: 2)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                                .frame(width: area.width * space.size.width, height: area.height * space.size.height)
                                .position(x: area.midX * space.size.width, y: area.midY * space.size.height)
                        }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(photo.taken.map { "Photo, \(Words.day($0))" } ?? "Photo")
        }
    }
}

/// Over the faces to name: one's photo, with the way to those next to it.
private struct FacePhotoScreen: View {
    @Environment(LibraryModel.self) private var library
    let faces: [FaceRef]
    let face: FaceRef
    let isIn: Bool
    /// Shows another one, or none.
    let show: (FaceRef?) -> Void
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            FacePhoto(face: face).frame(maxWidth: .infinity, maxHeight: .infinity)
            if let taken = library.index.photos[face.photo]?.taken {
                Text(Words.day(taken)).font(.callout).foregroundStyle(Design.ink2)
            }
            HStack(spacing: 10) {
                step("Previous", "chevron.left", by: -1).keyboardShortcut(.leftArrow, modifiers: [])
                step("Next", "chevron.right", by: 1).keyboardShortcut(.rightArrow, modifiers: [])
                Spacer(minLength: 0)
                Button(isIn ? "Take Out" : "Put Back", action: toggle).buttonStyle(SecondButtonStyle())
                Button("Done") { show(nil) }.buttonStyle(MainButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Design.background)
    }

    private func step(_ title: String, _ symbol: String, by count: Int) -> some View {
        let next = faces.firstIndex(of: face).map { $0 + count }.flatMap {
            faces.indices.contains($0) ? faces[$0] : nil
        }
        return Button(title, systemImage: symbol) { show(next) }
            .labelStyle(.iconOnly)
            .buttonStyle(SecondButtonStyle())
            .opacity(next == nil ? 0.4 : 1)
            .disabled(next == nil)
    }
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
