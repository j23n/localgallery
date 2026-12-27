import GalleryModel
import SwiftUI

/// Different dates, places or captions of one photo.
struct DetailsReview: View {
    @Environment(\.horizontalSizeClass) private var width
    let photo: Photo
    let options: DetailOptions
    let answer: (ReviewAnswer) -> Void
    @State private var taken: String?
    @State private var place: String?
    @State private var caption: String?

    init(photo: Photo, options: DetailOptions, answer: @escaping (ReviewAnswer) -> Void) {
        self.photo = photo
        self.options = options
        self.answer = answer
        _taken = State(initialValue: options.taken.first(where: \.isShown)?.id)
        _place = State(initialValue: options.place.first(where: \.isShown)?.id)
        _caption = State(initialValue: options.caption.first(where: \.isShown)?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ReviewPicture(photo: photo)
                    OptionList(title: "Date taken", options: options.taken, picked: $taken, text: Words.taken)
                    OptionList(title: "Place", options: options.place, picked: $place, text: name)
                    OptionList(title: "Caption", options: options.caption, picked: $caption) {
                        $0.isEmpty ? "None" : $0
                    }
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            HStack {
                if width != .compact { Spacer(minLength: 0) }
                Button("Save") { answer(.useDetails(taken: taken, place: place, caption: caption)) }
                    .buttonStyle(MainButtonStyle(isWide: width == .compact))
                    .disabled(!isAnswered)
            }
            .padding(16)
        }
    }

    /// With the coordinates when two of the places are in one town.
    private func name(_ place: Place) -> String {
        let name = Words.place(place)
        let same = options.place.filter { Words.place($0.value) == name }
        return same.count > 1 ? "\(name)\n\(Words.coordinates(place))" : name
    }

    private var isAnswered: Bool {
        (options.taken.isEmpty || taken != nil) && (options.place.isEmpty || place != nil)
            && (options.caption.isEmpty || caption != nil)
    }
}

/// One value to choose from what the devices have.
private struct OptionList<Value: Hashable & Codable & Sendable>: View {
    let title: String
    let options: [ReviewOption<Value>]
    @Binding var picked: String?
    let text: (Value) -> String

    var body: some View {
        if !options.isEmpty {
            Text(title).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
            ForEach(options) { option in
                Button {
                    picked = option.id
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            OptionTitle(isShown: option.isShown) {
                                Text(text(option.value)).font(.body.weight(.medium))
                            }
                            Text(Words.author(option.author)).font(.caption).foregroundStyle(Design.ink2)
                        }
                        Spacer(minLength: 0)
                        ChoiceMark(isOn: picked == option.id)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .chosen(picked == option.id)
            }
        }
    }
}

private struct ReviewPicture: View {
    let photo: Photo

    var body: some View {
        PictureView(key: PictureKey(photo, size: .preview), contentMode: .fit, placeholder: .thumb)
            .frame(height: 280)
            .frame(maxWidth: .infinity)
            .clipShape(.rect(cornerRadius: Design.cardRadius))
            .accessibilityLabel(photo.caption.isEmpty ? photo.name : photo.caption)
    }
}

/// Deleted on one device and changed on another.
struct DeletedReview: View {
    let photo: Photo
    let by: Author
    let change: Author
    let changed: [ChangedField]
    let answer: (ReviewAnswer) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ReviewPicture(photo: photo)
                    VStack(alignment: .leading, spacing: 14) {
                        ReviewEvent("trash", isRestored ? "Erased for good" : "Deleted", by)
                        Divider()
                        if isRestored {
                            ReviewEvent("arrow.uturn.backward", "Restored", change)
                        } else {
                            ReviewEvent("slider.horizontal.3", "\(what) changed", change)
                        }
                    }
                    .padding(14)
                    .card()
                    Text(
                        "The other device didn’t know that you deleted it, so it’s back for now. If you delete it again, it stays in Recently Deleted for 30 days."
                    )
                    .font(.subheadline)
                    .foregroundStyle(Design.ink2)
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            ReviewButtons(
                main: "Keep the Photo", mainAction: { answer(.keepPhoto) },
                second: "Delete Again", secondAction: { answer(.deletePhoto) }, secondColor: Design.destructive)
        }
    }

    /// Taken out of Recently Deleted on one device and erased on the other.
    private var isRestored: Bool { changed == [.restored] }

    private var what: String {
        let names = changed.map { field in
            switch field {
            case .edit: "picture"
            case .taken: "date"
            case .place: "place"
            case .caption: "caption"
            case .tags: "tags"
            case .people: "people"
            case .album: "album"
            case .favorite: "favorite"
            case .restored: "place in the library"
            case .chosen: "choice from similar photos"
            }
        }
        return names.isEmpty ? "Something" : Words.capitalized(names.formatted(.list(type: .and)))
    }
}

/// An album or folder that was deleted on one device and changed on another.
struct DeletedAlbumReview: View {
    let album: Album
    let by: Author
    let change: Author
    let answer: (ReviewAnswer) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    AlbumRow(album: album).padding(14).card()
                    VStack(alignment: .leading, spacing: 14) {
                        ReviewEvent("trash", "Deleted", by)
                        Divider()
                        ReviewEvent("slider.horizontal.3", "Changed", change)
                    }
                    .padding(14)
                    .card()
                    Text(
                        "The other device didn’t know that you deleted it, so it’s back for now. \(whatStays)"
                    )
                    .font(.subheadline)
                    .foregroundStyle(Design.ink2)
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            ReviewButtons(
                main: isFolder ? "Keep the Folder" : "Keep the Album", mainAction: { answer(.keepAlbum) },
                second: "Delete Again", secondAction: { answer(.deleteAlbum) }, secondColor: Design.destructive)
        }
    }

    private var isFolder: Bool { album.kind == .folder }

    private var whatStays: String {
        isFolder
            ? "If you delete it again, the albums in it stay and move to the top level."
            : "If you delete it again, its photos stay in the library."
    }
}

/// What someone did on one of the devices, and when.
private struct ReviewEvent: View {
    let symbol: String
    let title: String
    let author: Author

    init(_ symbol: String, _ title: String, _ author: Author) {
        self.symbol = symbol
        self.title = title
        self.author = author
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).foregroundStyle(Design.accentText).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(Words.author(author)).font(.caption).foregroundStyle(Design.ink2)
            }
        }
    }
}

/// One person with two names.
struct NameReview: View {
    let person: Person
    let options: [ReviewOption<String>]
    let answer: (ReviewAnswer) -> Void
    @State private var picked: String?

    var body: some View {
        let choice = picked ?? options.first(where: \.isShown)?.id ?? options.first?.id
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PersonPicture(person: person).frame(width: 150, height: 150).frame(maxWidth: .infinity)
                    OptionList(
                        title: "What’s their name?", options: options,
                        picked: Binding {
                            choice
                        } set: {
                            picked = $0
                        }, text: { $0 })
                }
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Save") { if let choice { answer(.useName(choice)) } }
                    .buttonStyle(MainButtonStyle())
                    .disabled(choice == nil)
            }
            .padding(16)
        }
    }
}

/// Two people with one name, who may be the same.
struct SamePersonReview: View {
    @Environment(LibraryModel.self) private var library
    let one: Person
    let other: Person
    let answer: (ReviewAnswer) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(alignment: .top, spacing: 24) {
                        face(one)
                        face(other)
                    }
                    Text("Are they the same person?").font(.title2.bold())
                    Text("Two devices each added someone called \(one.name). Merging puts all their photos under one.")
                        .foregroundStyle(Design.ink2)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 620)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            ReviewButtons(
                main: "Merge Them", mainAction: { answer(.mergePeople) },
                second: "They’re Two People", secondAction: { answer(.keepPeopleApart) })
        }
    }

    private func face(_ person: Person) -> some View {
        VStack(spacing: 6) {
            PersonPicture(person: person).frame(maxWidth: 150)
            Text(person.name).font(.headline)
            Text(Words.photos(library.index.photosOfPerson[person.id]?.count ?? 0)).font(.caption)
                .foregroundStyle(Design.ink2)
        }
    }
}
