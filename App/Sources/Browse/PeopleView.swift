import GalleryModel
import SwiftUI

struct PeopleView: View {
    @Environment(LibraryModel.self) private var library
    /// How many tiles fit next to each other, or nil until the width is known.
    @State private var columns: Int?
    /// Whether all faces without a name show, not only two rows of them.
    @State private var showsAllFaces = false

    var body: some View {
        let people = library.visiblePeople
        let groups = library.state.faceGroups
        let finding = library.state.faceFinding
        ScrollView {
            if library.asksAboutFaces {
                FindPeopleCard().padding([.horizontal, .top], 16).frame(maxWidth: .infinity, alignment: .leading)
            }
            if finding.isOn == true, finding.waiting > 0 {
                Text("Still looking at \(Words.photos(finding.waiting))")
                    .font(.callout)
                    .foregroundStyle(Design.ink2)
                    .padding([.horizontal, .top], 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !groups.isEmpty {
                // The largest groups first. Named ones make room for others.
                let shown =
                    showsAllFaces
                    ? groups.count : TileSize.shown(groups.count, of: groups.count, room: 2 * (columns ?? 1))
                grid {
                    ForEach(groups.prefix(shown)) { FaceGroupCard(group: $0) }
                    if shown < groups.count {
                        Button { showsAllFaces = true } label: { ShowAllTile(what: "Faces") }
                            .buttonStyle(.plain)
                    }
                }
                Divider().padding(.horizontal, 16)
            }
            grid {
                ForEach(people) { person in
                    NavigationLink(value: Route.person(person.id)) { PersonCard(person: person) }
                }
            }
            .buttonStyle(.plain)
            if !hidden.isEmpty {
                Menu("\(hidden.count) hidden") {
                    ForEach(hidden) { person in
                        Button("Show \(person.name)") { library.send(.setPersonHidden(person.id, false)) }
                    }
                }
                .fixedSize()
                .padding()
            }
        }
        .onGeometryChange(for: Int.self) {
            TileSize.page.columns(onPage: $0.size.width)
        } action: {
            columns = $0
        }
        .background(Design.background)
        .overlay {
            if people.isEmpty, groups.isEmpty, !library.asksAboutFaces {
                ContentUnavailableView("No people yet", systemImage: "person.crop.circle")
            }
        }
        .navigationTitle("People")
    }

    @ViewBuilder private func grid(@ViewBuilder content: () -> some View) -> some View {
        if let columns {
            LazyVGrid(columns: TileSize.grid(columns), spacing: TileSize.gap) { content() }.padding(TileSize.margin)
        }
    }

    private var hidden: [Person] { library.state.people.filter(\.isHidden).sorted { $0.name < $1.name } }
}

struct PersonCard: View {
    @Environment(LibraryModel.self) private var library
    let person: Person

    var body: some View {
        PersonPicture(person: person, isRound: false)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(person.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if person.isFeatured {
                            Image(systemName: "star.fill").font(.caption2).accessibilityLabel("Featured")
                        }
                    }
                    Text(Words.photos(library.index.photosOfPerson[person.id]?.count ?? 0)).font(.caption)
                }
                .foregroundStyle(.white)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
            .contextMenu { PersonActions(person: person) }
    }
}

struct PersonPicture: View {
    @Environment(LibraryModel.self) private var library
    let person: Person
    /// Their face on this photo, instead of on their cover.
    var photo: Photo?
    /// Otherwise it's a square with a text on it.
    var isRound = true

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let cover = photo ?? library.cover(of: person) {
                    Portrait(
                        photo: cover, face: cover.faces.first { $0.person == person.id }, hasText: !isRound)
                } else {
                    Design.grouped.overlay { Image(systemName: "person").foregroundStyle(Design.ink3) }
                }
            }
            .clipShape(isRound ? AnyShape(.circle) : AnyShape(.rect))
    }
}

/// A face, or the whole photo when none is marked on it.
struct Portrait: View {
    let photo: Photo
    let face: Face?
    /// Whether a text covers its lower part.
    var hasText = false

    var body: some View {
        if let part = face.flatMap({ FacePart(photo, $0, hasText: hasText) }) {
            FacePartView(part: part, isHere: part.size == .thumb || photo.onDevice.contains(.preview))
        } else {
            PictureView(key: PictureKey(photo, size: .thumb))
        }
    }
}

private struct FacePartView: View {
    @Environment(LibraryModel.self) private var library
    let part: FacePart
    /// Whether the picture that it's cut from is on this device.
    let isHere: Bool

    @State private var loaded: (part: FacePart, bitmap: Bitmap)?

    var body: some View {
        ZStack {
            if let bitmap = library.faces.cached(part) ?? (loaded?.part == part ? loaded?.bitmap : nil) {
                Image(decorative: bitmap.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Design.grouped
            }
        }
        .task(id: part) { await load() }
        // A lazy grid keeps the state of what has scrolled away.
        .onDisappear { loaded = nil }
    }

    private func load() async {
        if !isHere, library.library.shelf?.has(part.name) != true, let sketch = try? await library.faces.sketch(part) {
            loaded = (part, sketch)
        }
        // Without it, the sketch stays, or an empty square.
        guard let bitmap = try? await library.faces.bitmap(part), !Task.isCancelled else { return }
        loaded = (part, bitmap)
    }
}

struct PersonMenu: View {
    let person: Person
    /// Lets the person pick photos.
    let select: () -> Void

    var body: some View {
        Menu("Person", systemImage: "ellipsis") {
            PersonActions(person: person)
            Divider()
            Button("Fix Wrong Photos…", systemImage: "person.crop.circle.badge.xmark", action: select)
        }
    }
}

private struct PersonActions: View {
    @Environment(LibraryModel.self) private var library
    let person: Person

    var body: some View {
        Button(person.isFeatured ? "Don’t Feature" : "Feature", systemImage: "star") {
            library.send(.setPersonFeatured(person.id, !person.isFeatured))
        }
        Button("Rename…", systemImage: "pencil") { library.renaming = .person(person) }
        ContactActions(person: person)
        Button("Choose Picture…", systemImage: "person.crop.square") { library.choosingPicture = person }
        Menu("Merge Into", systemImage: "person.2") {
            ForEach(library.visiblePeople.filter { $0.id != person.id }) { other in
                Button(other.name) {
                    library.question = LibraryModel.Question(
                        title: "Merge \(person.name) into \(other.name)?",
                        message: "All their photos go to \(other.name). You can’t separate them again.",
                        action: "Merge", change: .mergePeople(into: other.id, from: person.id))
                }
            }
        }
        Button("Hide", systemImage: "eye.slash") { library.send(.setPersonHidden(person.id, true)) }
    }
}
