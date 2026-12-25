import GalleryModel
import SwiftUI

struct PeopleView: View {
    @Environment(LibraryModel.self) private var library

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
                grid { ForEach(groups.prefix(12)) { FaceGroupCard(group: $0) } }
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
        .background(Design.background)
        .overlay {
            if people.isEmpty, groups.isEmpty, !library.asksAboutFaces {
                ContentUnavailableView("No people yet", systemImage: "person.crop.circle")
            }
        }
        .navigationTitle("People")
    }

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) { content() }.padding(16)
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
        guard let frame = photo.frame, let face, let area = frame.shown(face.area)
        else { return nil }
        return (area.portrait(aspect: frame.aspect, hasText: hasText), frame.aspect)
    }

    /// A small face needs the large picture.
    private func size(_ part: FaceArea, _ aspect: Double) -> PictureSize {
        let width = Double(PictureSize.thumb.longestSide) * min(1, aspect)
        return part.width * width >= 160 ? .thumb : .preview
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
