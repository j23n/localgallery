import GalleryModel
import SwiftUI

/// Photos with a person's name that show somebody else.
struct WrongPhotos: Identifiable {
    let id = UUID()
    let person: Person
    let photos: [Photo]
    /// Called after the person was taken off.
    var isDone: @MainActor () -> Void = {}
}

/// What can be done with one of a person's photos.
struct PersonPhotoActions: View {
    @Environment(LibraryModel.self) private var library
    let person: Person
    let photo: Photo

    var body: some View {
        CoverButton(person: person, photo: photo)
        Button("Not \(person.name)…", systemImage: "person.crop.circle.badge.xmark") {
            library.wrongPhotos = WrongPhotos(person: person, photos: [photo])
        }
    }
}

/// Takes a person off some photos, or says who it is instead.
struct WrongPhotosSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let wrong: WrongPhotos

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                            ForEach(wrong.photos) { photo in
                                PersonPicture(person: wrong.person, photo: photo, isRound: false)
                                    .clipShape(.rect(cornerRadius: 10))
                            }
                        }
                        .accessibilityHidden(true)
                        Text(
                            "The photos stay in your library, and LocalGallery doesn’t put \(wrong.person.name)’s name back."
                        )
                        .foregroundStyle(Design.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        Button("Take \(wrong.person.name) off \(Words.photos(wrong.photos.count))") { take(nil) }
                            .buttonStyle(MainButtonStyle())
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Or say who it is").font(.headline)
                            PersonField(
                                prompt: "Name", without: [wrong.person.id], isOpen: true, takesKeyboard: false,
                                starts: { scroll.show(Self.field) }, pick: take
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                        .id(Self.field)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Design.background)
            .navigationTitle("Not \(wrong.person.name)")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 520, height: 560)
        #endif
    }

    private static let field = "name"

    private func take(_ instead: PersonChoice?) {
        library.send(.removePerson(wrong.photos.map(\.id), wrong.person.id, instead: instead))
        wrong.isDone()
        dismiss()
    }
}

/// Picks the photo that stands for a person.
struct PersonPictureSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let person: Person

    var body: some View {
        let current = library.index.people[person.id].flatMap { library.cover(of: $0) }?.id
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                    ForEach(library.index.photosOfPerson[person.id] ?? []) { photo in
                        Button {
                            library.send(.setPersonCover(person.id, photo.id))
                            dismiss()
                        } label: {
                            picture(photo, isCurrent: photo.id == current)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(Design.background)
            .navigationTitle("Picture of \(person.name)")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .foregroundStyle(Design.ink)
        #if os(macOS)
            .frame(width: 520, height: 560)
        #endif
    }

    private func picture(_ photo: Photo, isCurrent: Bool) -> some View {
        PersonPicture(person: person, photo: photo, isRound: false)
            .overlay(alignment: .bottomTrailing) {
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Design.ink, Design.accent)
                        .font(.title3)
                        .padding(6)
                }
            }
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
            .accessibilityElement()
            .accessibilityLabel(photo.taken.map { "Photo, \(Words.day($0))" } ?? "Photo")
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

extension ScrollViewProxy {
    /// Moves a name's field up once the keyboard is there, which would cover
    /// the people below it.
    @MainActor func show(_ field: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation { scrollTo(field, anchor: .top) }
        }
    }
}
