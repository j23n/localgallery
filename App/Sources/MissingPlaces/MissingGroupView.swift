import GalleryModel
import GalleryPlaces
import SwiftUI

/// A group of photos without a place, by day. The person can pick days that were
/// somewhere else.
struct MissingGroupView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let id: MissingPlaces.Group.ID
    /// Its photos when it opened. The group has another ID once some have a place.
    @State private var photos: Set<EntityID> = []
    @State private var picked: Set<EntityID> = []
    @State private var placing: PlaceQuestion?
    @State private var columns = 4

    var body: some View {
        Group {
            if let (group, isPlaced) = found {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        header(group)
                        LazyVStack(spacing: 0) {
                            ForEach(group.days, id: \.photos.first) { day in
                                row(day, isAlone: group.days.count == 1)
                                if day != group.days.last { Divider() }
                            }
                        }
                        .card()
                    }
                    .padding(16)
                }
                .safeAreaInset(edge: .bottom) { buttons(group, isPlaced: isPlaced) }
                .onChange(of: group.photos, initial: true) { photos.formUnion(group.photos) }
                .navigationTitle(library.title(of: group))
                .task {
                    if Launch.addsPlace {
                        placing = PlaceQuestion(photos: group.photos, place: group.suggestion?.place)
                    }
                }
            } else if library.missing.isLoaded {
                ContentUnavailableView("These photos have a place", systemImage: "mappin.and.ellipse")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Int.self) {
            max(4, Int(($0.size.width - 60) / 96))
        } action: {
            columns = $0
        }
        .background(Design.background)
        .inlineTitle()
        .withoutTabBar()
        .onEscape(placing == nil) { dismiss() }
        .sheet(item: $placing) { question in PlacePicker(question: question) { leave(question.photos) } }
    }

    private var found: (group: MissingPlaces.Group, isPlaced: Bool)? {
        let all = library.missing.found
        func first(_ groups: [MissingPlaces.Group]) -> MissingPlaces.Group? {
            groups.first { $0.id == id }
                ?? (photos.isEmpty ? nil : groups.first { !photos.isDisjoint(with: $0.photos) })
        }
        return first(all.groups).map { ($0, false) } ?? first(all.placed).map { ($0, true) }
    }

    private func header(_ group: MissingPlaces.Group) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.suggestion.map { Words.around($0.place) } ?? "Unknown place").font(.title2.weight(.semibold))
            Text(([library.facts(about: group)] + cameras(group)).joined(separator: ", ")).font(.callout)
                .foregroundStyle(Design.ink2)
            ForEach(group.suggestion?.reasons ?? [], id: \.self) { reason in
                Label(library.words(for: reason), systemImage: symbol(reason)).font(.callout)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func cameras(_ group: MissingPlaces.Group) -> [String] {
        let all = Set(group.photos.compactMap { library.index.photos[$0]?.camera })
        return all.count > 2 ? [] : all.sorted()
    }

    private func symbol(_ reason: MissingPlaces.Reason) -> String {
        switch reason {
        case .photos: "clock"
        case .album: "photo.stack"
        case .names: "doc"
        }
    }

    // MARK: Days

    private func row(_ day: MissingPlaces.Day, isAlone: Bool) -> some View {
        let isPicked = picked.isSuperset(of: day.photos)
        let title = day.day.map(Words.dayAndMonth) ?? "Without a Date"
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if isPicked { picked.subtract(day.photos) } else { picked.formUnion(day.photos) }
            } label: {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(Words.photos(day.photos.count)).font(.callout).foregroundStyle(Design.ink2)
                    if !isAlone {
                        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isPicked ? Design.accentText : Design.ink3)
                    }
                }
                .contentShape(.rect)
            }
            .disabled(isAlone)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            HStack(spacing: 3) {
                ForEach(0..<columns, id: \.self) { place in
                    if let photo = photo(place, of: day.photos) {
                        NavigationLink(value: Route.photo(photo.id, source(day))) { ThumbView(photo: photo, radius: 4) }
                    } else {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    /// Those that fit come from the whole day.
    private func photo(_ place: Int, of photos: [EntityID]) -> Photo? {
        let count = min(columns, photos.count)
        return place < count ? library.index.photos[photos[place * photos.count / count]] : nil
    }

    /// Next to a photo are all from that day, also those with a place.
    private func source(_ day: MissingPlaces.Day) -> PhotoSource {
        day.day.map { .search(PhotoSearch(dates: PhotoDates($0, $0))) } ?? .all
    }

    // MARK: Done

    private func buttons(_ group: MissingPlaces.Group, isPlaced: Bool) -> some View {
        let some = group.photos.filter(picked.contains)
        let photos = some.isEmpty ? group.photos : some
        let place = group.suggestion?.place
        let count = some.isEmpty ? "" : " \(Words.photos(some.count))"
        return HStack(spacing: 8) {
            if isPlaced {
                Button("Remove") { settle(photos, nil) }.buttonStyle(SecondButtonStyle(isWide: true))
            }
            Button(place == nil ? "Add Place…" : "Change…") { placing = PlaceQuestion(photos: photos, place: place) }
                .buttonStyle(SecondButtonStyle(isWide: true))
            if !isPlaced, let place {
                Button("Confirm\(count)") { settle(photos, place) }.buttonStyle(MainButtonStyle(isWide: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func settle(_ photos: [EntityID], _ place: Place?) {
        library.send(.setPlace(photos, place))
        leave(photos)
    }

    /// Goes back once nothing is left of the group.
    private func leave(_ done: [EntityID]) {
        picked = []
        if photos.isSubset(of: done) { dismiss() } else { photos.subtract(done) }
    }
}
