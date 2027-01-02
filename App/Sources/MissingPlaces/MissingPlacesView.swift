import GalleryModel
import GalleryPlaces
import SwiftUI

/// The photos without a place in groups, with a suggestion where there's one,
/// and those that got their place.
struct MissingPlacesView: View {
    enum Part: String, CaseIterable {
        case check = "To Check"
        case unknown = "Unknown"
        case placed = "Placed"
    }

    @Environment(LibraryModel.self) private var library
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var chosen: Part?
    /// The row that the keys are for.
    @State private var current: MissingPlaces.Group.ID?
    @State private var placing: PlaceQuestion?
    @State private var isWide = false
    /// Whether it asks if all suggestions are meant, or those that are nearly certain.
    @State private var confirmsAll = false
    /// Without the focus, the keys wouldn't reach the screen.
    @FocusState private var isFocused: Bool

    var body: some View {
        let found = library.missing.found
        let part = part(found)
        let groups = groups(part, found)
        ScrollViewReader { scroll in
            SteadyScrollView {
                LazyVStack(spacing: 0) {
                    summary(found, part).padding(.bottom, 16)
                    PlacedNote().padding(.bottom, library.missing.placed == nil ? 0 : 16)
                    if isWide {
                        rows(groups, part)
                    } else {
                        // One card on an iPhone, and two next to each other in a window.
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 320), spacing: 12, alignment: .top)], spacing: 12
                        ) {
                            rows(groups, part)
                        }
                    }
                }
                .padding(16)
            }
            .onChange(of: current) { if let current { withAnimation { scroll.scrollTo(current) } } }
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width > 900
        } action: {
            isWide = $0
        }
        .background(Design.background)
        .overlay { if library.missing.isLoaded, groups.isEmpty { nothing(part) } }
        .navigationTitle("Missing Places")
        .sheet(item: $placing) { PlacePicker(question: $0) }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.downArrow) { move(1, groups) }
        .onKeyPress(.upArrow) { move(-1, groups) }
        .onKeyPress(.return) {
            guard part == .check, let group = groups.first(where: { $0.id == current }) else { return .ignored }
            _ = move(group.id == groups.last?.id ? -1 : 1, groups)
            confirm(group)
            return .handled
        }
        .task { await takeFocus() }
        // What was confirmed some time ago doesn't come up again.
        .task { library.missing.forgetLast() }
    }

    /// The sidebar can still have the focus while the screen comes in, so it asks
    /// again until it has it.
    private func takeFocus() async {
        for _ in 0..<20 {
            isFocused = true
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil, !isFocused else { return }
        }
    }

    private func rows(_ groups: [MissingPlaces.Group], _ part: Part) -> some View {
        ForEach(groups) { group in
            MissingPlacesRow(
                group: group, part: part, isWide: isWide, isCurrent: group.id == current,
                isFirst: group.id == groups.first?.id, isLast: group.id == groups.last?.id,
                confirm: { confirm(group) }, remove: { library.send(.setPlace(group.photos, nil)) },
                change: { placing = PlaceQuestion(group) })
        }
    }

    /// The first that has something, until the person picks one.
    private func part(_ found: MissingPlaces) -> Part {
        chosen ?? Part.allCases.first { !groups($0, found).isEmpty } ?? .check
    }

    private func groups(_ part: Part, _ found: MissingPlaces) -> [MissingPlaces.Group] {
        switch part {
        case .check: found.suggested
        case .unknown: found.unknown
        case .placed: found.placed
        }
    }

    private func move(_ step: Int, _ groups: [MissingPlaces.Group]) -> KeyPress.Result {
        guard !groups.isEmpty else { return .ignored }
        let place = groups.firstIndex { $0.id == current }
        current = groups[min(groups.count - 1, max(0, place.map { $0 + step } ?? 0))].id
        return .handled
    }

    private func confirm(_ group: MissingPlaces.Group) {
        library.missing.confirm(library.missing.found.places(of: group), in: library)
    }

    // MARK: The top

    private func summary(_ found: MissingPlaces, _ part: Part) -> some View {
        let counts = Part.allCases.map { part in groups(part, found).reduce(0) { $0 + $1.count } }
        return VStack(alignment: .leading, spacing: 12) {
            Text("\(Words.photos(counts[0] + counts[1])) without a place").font(.title3.weight(.semibold))
            bar(counts)
            HStack(spacing: 0) {
                ForEach(Array(zip(Part.allCases, counts)), id: \.0) { item, count in
                    Button {
                        chosen = item
                        current = nil
                    } label: {
                        VStack(spacing: 1) {
                            Text(item.rawValue).fontWeight(.semibold)
                            Text(count.formatted()).font(.callout).foregroundStyle(Design.ink2)
                        }
                        .lineLimit(1)
                        // Larger, the names wouldn't fit next to each other.
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if item == part {
                                RoundedRectangle(cornerRadius: 10).fill(Design.card).shadow(
                                    color: .black.opacity(0.1), radius: 2, y: 1)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(item == part ? .isSelected : [])
                }
            }
            .buttonStyle(.plain)
            .padding(3)
            .background(Design.grouped, in: .rect(cornerRadius: 13))
            if part == .check, counts[0] > 0 { confirmAll(counts[0], certain: found.certain.count) }
        }
        .padding(16)
        .card()
    }

    private func confirmAll(_ count: Int, certain: Int) -> some View {
        // Next to each other, or below where large text has no room for that.
        let isBelow = textSize >= .xxxLarge
        let layout =
            isBelow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        return layout {
            if certain > 0 { Text("\(certain.formatted()) nearly certain").font(.callout).foregroundStyle(Design.ink2) }
            if !isBelow { Spacer() }
            Button("Confirm All…") { confirmsAll = true }
                .buttonStyle(SecondButtonStyle())
                .confirmationDialog("Confirm All", isPresented: $confirmsAll) {
                    if certain > 0, certain < count {
                        Button("\(certain.formatted()) Nearly Certain") { confirmAll(onlyCertain: true) }
                    }
                    Button("All \(count.formatted()) Photos") { confirmAll(onlyCertain: false) }
                }
        }
    }

    private func confirmAll(onlyCertain: Bool) {
        current = nil
        library.missing.confirm(library.missing.suggestions(onlyCertain: onlyCertain), in: library)
    }

    private func bar(_ counts: [Int]) -> some View {
        let total = CGFloat(max(1, counts.reduce(0, +)))
        let shares = counts.map { CGFloat($0) / total }
        return GeometryReader { room in
            HStack(spacing: 0) {
                Design.accent.frame(width: room.size.width * shares[2])
                Design.accent.opacity(0.45).frame(width: room.size.width * shares[0])
                Design.grouped
            }
        }
        .frame(height: 10)
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }

    private func nothing(_ part: Part) -> some View {
        ContentUnavailableView(
            part == .placed ? "No places added yet" : part == .check ? "Nothing to check" : "No unknown places",
            systemImage: "mappin.slash")
    }
}

/// A group with its pictures, its place, and what can be done.
private struct MissingPlacesRow: View {
    @Environment(LibraryModel.self) private var library
    let group: MissingPlaces.Group
    let part: MissingPlacesView.Part
    let isWide: Bool
    let isCurrent: Bool
    let isFirst: Bool
    let isLast: Bool
    /// Takes the suggestion.
    let confirm: () -> Void
    /// Takes the places away.
    let remove: () -> Void
    let change: () -> Void

    var body: some View {
        if isWide { row } else { card }
    }

    /// In a wide window, the rows are one card.
    private var row: some View {
        HStack(spacing: 14) {
            link {
                HStack(spacing: 14) {
                    pictures.frame(width: 190)
                    title.frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
                }
            }
            if let suggestion = group.suggestion { place(suggestion).frame(maxWidth: .infinity, alignment: .leading) }
            HStack(spacing: 14) { buttons(isWide: false) }
        }
        .padding(12)
        .background(isCurrent ? Design.soft : Design.card)
        .overlay(alignment: .bottom) { if !isLast { Divider() } }
        .clipShape(
            .rect(
                topLeadingRadius: isFirst ? Design.cardRadius : 0, bottomLeadingRadius: isLast ? Design.cardRadius : 0,
                bottomTrailingRadius: isLast ? Design.cardRadius : 0, topTrailingRadius: isFirst ? Design.cardRadius : 0
            ))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            link {
                VStack(alignment: .leading, spacing: 10) {
                    pictures
                    title
                }
            }
            if let suggestion = group.suggestion { place(suggestion) }
            HStack(spacing: 8) { buttons(isWide: true) }
        }
        .padding(10)
        .card()
        .overlay {
            if isCurrent { RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(Design.accent, lineWidth: 2) }
        }
    }

    private func link(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationLink(value: Route.missingGroup(group.id)) { content().contentShape(.rect) }.buttonStyle(.plain)
    }

    private var pictures: some View {
        // From the whole group, not only its first minutes.
        let photos = group.photos
        let count = min(4, photos.count)
        return HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { place in
                if place < count, let photo = library.index.photos[photos[place * photos.count / count]] {
                    ThumbView(photo: photo)
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(library.title(of: group)).font(.headline)
            Text(library.facts(about: group)).font(.callout).foregroundStyle(Design.ink2)
        }
    }

    private func place(_ suggestion: MissingPlaces.Suggestion) -> some View {
        PhotoFact(
            symbol: "mappin.and.ellipse",
            title: part == .placed && suggestion.others.isEmpty
                ? Words.place(suggestion.place) : Words.around(suggestion)
        ) {
            if let reason = suggestion.reasons.first { Text(library.words(for: reason)) }
        }
    }

    @ViewBuilder private func buttons(isWide: Bool) -> some View {
        switch part {
        case .check:
            Button("Change…", action: change).buttonStyle(SecondButtonStyle(isWide: isWide))
            Button("Confirm", action: confirm).buttonStyle(MainButtonStyle(isWide: isWide))
        case .unknown:
            Button("Add Place…", action: change).buttonStyle(SecondButtonStyle(isWide: isWide))
        case .placed:
            Button("Remove", action: remove).buttonStyle(SecondButtonStyle(isWide: isWide))
            Button("Change…", action: change).buttonStyle(SecondButtonStyle(isWide: isWide))
        }
    }
}

/// How many photos just got a place, with a way back.
struct PlacedNote: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if let count = library.missing.placed {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Design.accentText)
                    .accessibilityHidden(true)
                Text("Place added to \(Words.photos(count))").fontWeight(.semibold)
                Spacer()
                Button("Undo") { library.missing.undo(in: library) }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(Design.accentText)
                    .frame(minWidth: 44, minHeight: 32)
                    .contentShape(.rect)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Design.soft, in: .rect(cornerRadius: 14))
        }
    }
}

extension PlaceQuestion {
    init(_ group: MissingPlaces.Group) {
        self.init(photos: group.photos, place: group.suggestion?.place)
    }
}

extension LibraryModel {
    /// Its album, or its month.
    func title(of group: MissingPlaces.Group) -> String {
        if let album = group.album.flatMap({ index.albums[$0] }) { return album.name }
        return group.dates.map { Words.dates(.month($0.first.year, $0.first.month)) } ?? "Without a Date"
    }

    /// Such as "May 12 – 26, 2007, 214 photos".
    func facts(about group: MissingPlaces.Group) -> String {
        [group.dates.map(Words.dates), Words.photos(group.count)].compactMap(\.self).joined(separator: ", ")
    }

    func words(for reason: MissingPlaces.Reason) -> String {
        switch reason {
        case .photos(let ids):
            let isPhone = ids.allSatisfy { self.index.photos[$0]?.camera?.contains("iPhone") == true }
            return
                "\(ids.count.formatted()) \(isPhone ? "iPhone " : "")\(ids.count == 1 ? "photo" : "photos") from around then"
        case .album(let id): return "Album “\(index.albums[id]?.name ?? "")”"
        case .names(let name): return "Files called “\(name)”"
        }
    }
}
