import GalleryModel
import SwiftUI

struct PeopleView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let people = library.visiblePeople
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                ForEach(people) { person in
                    NavigationLink(value: Route.person(person.id)) { PersonCard(person: person) }
                }
            }
            .buttonStyle(.plain)
            .padding(16)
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
        .background(Design.background)
        .overlay {
            if people.isEmpty { ContentUnavailableView("No people yet", systemImage: "person.crop.circle") }
        }
        .navigationTitle("People")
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
    var isRound = true

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let cover = photo ?? library.cover(of: person) {
                    Portrait(photo: cover, person: person.id)
                } else {
                    Design.grouped.overlay { Image(systemName: "person").foregroundStyle(Design.ink3) }
                }
            }
            .clipShape(isRound ? AnyShape(.circle) : AnyShape(.rect))
    }
}

/// The person's face, or the whole photo when no face of theirs is marked on it.
private struct Portrait: View {
    let photo: Photo
    let person: EntityID

    var body: some View {
        if let (part, aspect) = part {
            GeometryReader { space in
                let width = space.size.width / part.width
                let height = space.size.width / part.height
                PictureView(key: PictureKey(photo, size: size(part, aspect)), placeholder: .thumb)
                    .frame(width: width, height: height)
                    .offset(x: -part.x * width, y: -part.y * height)
            }
            // The picture is larger than what shows of it.
            .allowsHitTesting(false)
        } else {
            PictureView(key: PictureKey(photo, size: .thumb))
        }
    }

    private var part: (FaceArea, aspect: Double)? {
        guard let frame = photo.frame, let face = photo.faces.first(where: { $0.person == person }),
            let area = frame.shown(face.area)
        else { return nil }
        return (area.portrait(aspect: frame.aspect), frame.aspect)
    }

    /// A small face needs the large picture.
    private func size(_ part: FaceArea, _ aspect: Double) -> PictureSize {
        let width = Double(PictureSize.thumb.longestSide) * min(1, aspect)
        return part.width * width >= 160 ? .thumb : .preview
    }
}

struct PersonMenu: View {
    let person: Person

    var body: some View { Menu("Person", systemImage: "ellipsis") { PersonActions(person: person) } }
}

private struct PersonActions: View {
    @Environment(LibraryModel.self) private var library
    let person: Person

    var body: some View {
        Button(person.isFeatured ? "Don’t Feature" : "Feature", systemImage: "star") {
            library.send(.setPersonFeatured(person.id, !person.isFeatured))
        }
        Button("Rename…", systemImage: "pencil") { library.renaming = .person(person) }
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
