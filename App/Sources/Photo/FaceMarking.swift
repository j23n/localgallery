import GalleryModel
import SwiftUI

extension Photo {
    /// Videos have no faces to mark, and nobody knows where a face of the
    /// original is in a finished picture from another app.
    var canMarkFaces: Bool { kind == .image && trashed == nil && frame != nil }
}

/// A photo with boxes around its faces. A click on one names it, and a drag
/// around another marks it.
struct FaceMarking: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let frame: PictureFrame

    /// The face that gets a name now.
    @State private var open: Face.ID?
    /// A new box, as a part of what's shown, until it has a name.
    @State private var new: FaceArea?
    @State private var isNaming = false

    var body: some View {
        Color.clear
            .aspectRatio(frame.aspect, contentMode: .fit)
            .overlay {
                PictureView(key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
            }
            .overlay { GeometryReader { space in boxes(in: space.size) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { hint.takesBottomRoom() }
            .onChange(of: photo.shownEdit) { new = nil }
    }

    private var hint: some View {
        Text("\(Self.verb) a face to name it. To mark another, drag a box around it.")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 14))
            .padding()
            .allowsHitTesting(false)
    }

    @ViewBuilder private func boxes(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).gesture(draw(in: size))
            ForEach(photo.faces) { face in
                if let area = frame.shown(face.area) {
                    let person = face.person.flatMap { library.index.people[$0] }
                    Button {
                        open = face.id
                    } label: {
                        FaceBox(area: area, size: size, name: person.map { face.isGuess ? "\($0.name)?" : $0.name })
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(person.map { "Face of \($0.name)" } ?? "Face without a name")
                    .popover(
                        isPresented: Binding(get: { open == face.id }, set: { if !$0, open == face.id { open = nil } })
                    ) {
                        FaceSheet(photo: photo, face: face, person: person) { open = nil }
                    }
                    .position(x: area.midX * size.width, y: area.midY * size.height)
                }
            }
            if let new {
                FaceBox(area: new, size: size, name: nil)
                    .popover(isPresented: $isNaming) {
                        NamingSheet(title: "Who is this?") { choice in
                            library.send(.addFace(photo.id, id: Face.newID(), frame.original(new), choice))
                            isNaming = false
                        } more: {
                        }
                    }
                    .position(x: new.midX * size.width, y: new.midY * size.height)
                    .onChange(of: isNaming) { if !isNaming { self.new = nil } }
            }
        }
    }

    private func draw(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { new = area(from: $0.startLocation, to: $0.location, in: size) }
            .onEnded { value in
                new = Self.finished(area(from: value.startLocation, to: value.location, in: size), aspect: frame.aspect)
                isNaming = new != nil
            }
    }

    private func area(from start: CGPoint, to end: CGPoint, in size: CGSize) -> FaceArea {
        FaceArea(
            x: min(start.x, end.x) / size.width, y: min(start.y, end.y) / size.height,
            width: abs(start.x - end.x) / size.width, height: abs(start.y - end.y) / size.height)
    }

    /// The box to keep. A click, or a drag too short for a face, stands for a
    /// box of a usual size around it.
    static func finished(_ area: FaceArea, aspect: Double) -> FaceArea? {
        let longest = max(1, aspect)
        guard area.width * aspect / longest < 0.02 || area.height / longest < 0.02 else { return area.inside }
        let side = 0.16 * min(1, aspect)
        return FaceArea(x: area.midX - side / aspect / 2, y: area.midY - side / 2, width: side / aspect, height: side)
            .inside
    }

    #if os(macOS)
        private static let verb = "Click"
    #else
        private static let verb = "Tap"
    #endif
}

private struct FaceBox: View {
    let area: FaceArea
    let size: CGSize
    let name: String?

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(.white, lineWidth: 2)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: area.width * size.width, height: area.height * size.height)
            .contentShape(.rect)
            .overlay(alignment: .bottom) {
                // Nothing at the box's lower edge, with the name below it.
                Color.clear.frame(height: 0).overlay(alignment: .top) { label }
            }
    }

    @ViewBuilder private var label: some View {
        if let name {
            Text(name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.black.opacity(0.6), in: .capsule)
                .fixedSize()
                .padding(.top, 4)
        }
    }
}

/// What can be done with a marked face.
private struct FaceSheet: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    let face: Face
    let person: Person?
    let close: () -> Void

    var body: some View {
        NamingSheet(title: person?.name ?? "Who is this?", without: person.map { [$0.id] } ?? []) { choice in
            finish(.nameFace(photo.id, face: face.id, choice))
        } more: {
            if let person {
                if face.isGuess {
                    Button("Yes, It’s \(person.name)", systemImage: "checkmark") {
                        finish(.nameFace(photo.id, face: face.id, .known(person.id)))
                    }
                }
                Button("Not \(person.name)", systemImage: "person.crop.circle.badge.xmark") {
                    finish(.unnameFace(photo.id, face: face.id))
                }
                CoverButton(person: person, photo: photo)
            }
            Button("Remove This Box", systemImage: "trash") { finish(.removeFace(photo.id, face: face.id)) }
        }
    }

    private func finish(_ change: LibraryChange) {
        library.send(change)
        close()
    }
}

/// A popover, or a sheet on an iPhone, that asks for a name.
struct NamingSheet<More: View>: View {
    let title: String
    var without: [EntityID] = []
    let pick: (PersonChoice) -> Void
    @ViewBuilder let more: More

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                PersonField(prompt: "Name", without: without, isOpen: true, pick: pick)
                    .textFieldStyle(.roundedBorder)
                VStack(alignment: .leading, spacing: 10) { more }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Design.accentText)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 260, idealWidth: 280, minHeight: 260, idealHeight: 320)
        .foregroundStyle(Design.ink)
        .background(Design.background)
        // Or a sheet is white in the corners beside the keyboard.
        .presentationBackground(Design.background)
        .presentationDetents([.medium, .large])
    }
}
