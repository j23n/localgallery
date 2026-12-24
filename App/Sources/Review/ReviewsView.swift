import GalleryModel
import SwiftUI

/// All open questions. In a wide window, the chosen one is beside the list.
struct ReviewsView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.horizontalSizeClass) private var width
    @State private var chosen: String?

    var body: some View {
        Group {
            if width == .compact {
                List { rows { review in NavigationLink(value: Route.review(review.id)) { ReviewRow(review: review) } } }
            } else if isEmpty {
                Color.clear
            } else {
                HStack(spacing: 0) {
                    Group {
                        // On the Mac, rows that come into an empty list are only
                        // as high as one line.
                        if library.isLoaded {
                            List(selection: shown) {
                                rows { review in
                                    ReviewRow(review: review).tag(review.id)
                                        #if os(iOS)
                                            .listRowBackground(highlight(review))
                                        #endif
                                }
                            }
                            .environment(\.defaultMinListRowHeight, 52)
                            #if os(iOS)
                                // Cards would touch the line next to them.
                                .listStyle(.plain)
                            #endif
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: 290)
                    Divider()
                    if let id = shown.wrappedValue {
                        ReviewView(id: id, isBesideList: true).id(id)
                    } else if library.isLoaded, !library.state.merged.isEmpty {
                        ContentUnavailableView("Nothing to review", systemImage: "checkmark.circle")
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Design.background)
        .overlay {
            if isEmpty {
                ContentUnavailableView(
                    "Nothing to review", systemImage: "checkmark.circle",
                    description: Text("Changes from your devices went together."))
            }
        }
        .navigationTitle("To Review")
        .inlineTitle()
        .onChange(of: library.state.reviews.map(\.id)) { before, now in
            // After an answer, the next question takes the place of this one.
            guard let id = chosen, !now.contains(id) else { return }
            let place = before.firstIndex(of: id) ?? 0
            chosen = now.isEmpty ? nil : now[min(place, now.count - 1)]
        }
    }

    private var isEmpty: Bool { library.state.reviews.isEmpty && library.state.merged.isEmpty }

    /// The first question until someone picks another.
    private var shown: Binding<String?> {
        Binding {
            chosen ?? library.state.reviews.first?.id
        } set: {
            chosen = $0
        }
    }

    #if os(iOS)
        private func highlight(_ review: Review) -> some View {
            RoundedRectangle(cornerRadius: 12)
                .fill(review.id == shown.wrappedValue ? Design.soft : .clear)
                .padding(.horizontal, 8)
        }
    #endif

    private var explanation: some View {
        Text("Your devices made different changes while they were apart. Both are kept until you choose.")
    }

    @ViewBuilder private func rows(@ViewBuilder row: @escaping (Review) -> some View) -> some View {
        if !library.state.reviews.isEmpty {
            Section {
                // A list on the Mac cuts a long header off after one line.
                if width != .compact {
                    explanation.foregroundStyle(Design.ink2).padding(.bottom, 6).listRowBackground(Color.clear)
                }
                ForEach(library.state.reviews) { row($0) }
            } header: {
                if width == .compact {
                    explanation.font(.subheadline).foregroundStyle(Design.ink2).textCase(nil)
                }
            }
        }
        if !library.state.merged.isEmpty {
            Section("Merged Without Asking") {
                ForEach(library.state.merged) { MergeRow(note: $0) }
                    .listRowBackground(width == .compact ? nil : Color.clear)
            }
        }
    }
}

private struct ReviewRow: View {
    @Environment(LibraryModel.self) private var library
    let review: Review

    var body: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: 44, height: 44)
                .overlay {
                    if let album = review.album.flatMap({ library.index.albums[$0] }) {
                        AlbumPicture(album: album)
                    } else if let photo = picture {
                        PictureView(key: PictureKey(photo, size: .thumb))
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(review.title(in: library)).font(.subheadline.weight(.semibold))
                Text(review.devices(in: library)).font(.caption).foregroundStyle(Design.ink2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var picture: Photo? {
        if let photo = review.photo { return library.index.photos[photo] }
        switch review.question {
        case .personName(let person, _), .samePerson(let person, _):
            return library.index.people[person].flatMap { library.cover(of: $0) }
        default: return nil
        }
    }
}

private struct MergeRow: View {
    let note: MergeNote

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.subheadline)
                Text(note.devices.formatted(.list(type: .and))).font(.caption).foregroundStyle(Design.ink2)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Design.accentText)
        }
    }

    private var text: String {
        switch note.what {
        case .addedToAlbum(let name, let photos): "\(Words.photos(photos)) added to \(name)"
        case .tags(let photos): "Tags on \(Words.photos(photos))"
        case .favorites(let photos): photos == 1 ? "1 favorite" : "\(photos) favorites"
        }
    }

    private var symbol: String {
        switch note.what {
        case .addedToAlbum: "rectangle.stack"
        case .tags: "tag"
        case .favorites: "heart"
        }
    }
}

extension Review {
    @MainActor func title(in library: LibraryModel) -> String {
        switch question {
        case .edits: "Two edits of one photo"
        case .details(_, let options):
            switch (options.taken.isEmpty, options.place.isEmpty, options.caption.isEmpty) {
            case (false, false, true): "Two dates and places"
            case (false, true, true): "Two dates"
            case (true, false, true): "Two places"
            case (true, true, false): "Two captions"
            default: "Different details"
            }
        case .deleted(_, _, _, [.restored]): "Erased and restored"
        case .deleted: "Deleted, then changed"
        case .deletedAlbum(let album, _, _):
            library.index.albums[album]?.kind == .folder
                ? "Folder deleted, then changed" : "Album deleted, then changed"
        case .personName: "Two names for a person"
        case .samePerson(let one, _): "Two people called \(library.index.people[one]?.name ?? "the same")"
        }
    }

    @MainActor func devices(in library: LibraryModel) -> String {
        let names: [String] =
            switch question {
            case .edits(let photo, let options, _):
                library.index.photos[photo]?.edits.filter { options.contains($0.id) }.map(\.author.device) ?? []
            case .details(_, let options):
                options.taken.map(\.author.device) + options.place.map(\.author.device)
                    + options.caption.map(\.author.device)
            case .deleted(_, let by, let change, _), .deletedAlbum(_, let by, let change): [by.device, change.device]
            case .personName(_, let options): options.map(\.author.device)
            case .samePerson: []
            }
        var seen: Set<String> = []
        let different = names.filter { seen.insert($0).inserted }
        return different.isEmpty ? "Added on two devices" : different.formatted(.list(type: .and))
    }
}

/// One question with its answers.
struct ReviewView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dismiss) private var dismiss
    let id: String
    /// The list goes on to the next question by itself. A question opened on
    /// its own, as from its photo, closes once it's answered.
    var isBesideList = false

    var body: some View {
        if let review = library.state.reviews.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 0) {
                if width != .compact {
                    Text(review.title(in: library)).font(.title2.bold()).padding([.horizontal, .top], 16)
                        .padding(.bottom, -10)
                        .accessibilityAddTraits(.isHeader)
                }
                screen(review).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Design.background)
            .navigationTitle(width == .compact ? review.title(in: library) : "To Review")
            .inlineTitle()
            .withoutTabBar()
        } else {
            ContentUnavailableView(
                "This is answered", systemImage: "checkmark.circle",
                description: Text("Every device shows the answer after its next sync.")
            )
            .background(Design.background)
        }
    }

    @ViewBuilder private func screen(_ review: Review) -> some View {
        switch review.question {
        case .edits(let photo, let options, let combined):
            if let photo = library.index.photos[photo] {
                EditsReview(photo: photo, options: options, combined: combined, answer: answer)
            }
        case .details(let photo, let options):
            if let photo = library.index.photos[photo] {
                DetailsReview(photo: photo, options: options, answer: answer)
            }
        case .deleted(let photo, let by, let change, let changed):
            if let photo = library.index.photos[photo] {
                DeletedReview(photo: photo, by: by, change: change, changed: changed, answer: answer)
            }
        case .deletedAlbum(let album, let by, let change):
            if let album = library.index.albums[album] {
                DeletedAlbumReview(album: album, by: by, change: change, answer: answer)
            }
        case .personName(let person, let options):
            if let person = library.index.people[person] {
                NameReview(person: person, options: options, answer: answer)
            }
        case .samePerson(let one, let other):
            if let one = library.index.people[one], let other = library.index.people[other] {
                SamePersonReview(one: one, other: other, answer: answer)
            }
        }
    }

    private func answer(_ answer: ReviewAnswer) {
        Task {
            if await library.perform(.answer(reviewID: id, answer)), !isBesideList { dismiss() }
        }
    }
}
