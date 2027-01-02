import GalleryModel
import GalleryPlaces
import MapKit
import SwiftUI

#if os(macOS)
    import AppKit
#endif

/// A group of photos without a place, by day. A day opens into parts, by time
/// and place. The person can pick days, parts or single photos that were
/// somewhere else.
struct MissingGroupView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(ScreenPath.self) private var path
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    let id: MissingPlaces.Group.ID
    /// Its photos when it opened. The group has another ID once some have a place.
    @State private var photos: Set<EntityID> = []
    @State private var details: MissingGroupDetails?
    /// How far the clock of each camera was off.
    @State private var clocks: [String: Double] = [:]
    /// Whether the photos get the right time too.
    @State private var correctsTimes = true
    @State private var picks = PhotoPicks()
    /// The days that show all their photos.
    @State private var open: Set<MissingGroupDetails.Day.ID> = []
    @State private var placing: PlaceQuestion?
    /// Apple sends the map, and so learns the area. That's why it takes a tap.
    @State private var showsMap = false
    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            if let (group, isPlaced) = found {
                page(group, isPlaced: isPlaced)
                    .onChange(of: group.photos, initial: true) { photos.formUnion(group.photos) }
                    .onChange(of: Version(library: library.version, group: group, clocks: clocks), initial: true) {
                        details = MissingGroupDetails(
                            group, in: library.missing.found, photos: library.index.photos, clocks: clocks)
                    }
                    .task {
                        if Launch.addsPlace { placing = PlaceQuestion(group) }
                    }
            } else if library.missing.isLoaded {
                ContentUnavailableView("These photos have a place", systemImage: "mappin.and.ellipse")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .background(Design.background)
        .inlineTitle()
        .withoutTabBar()
        .onEscape(placing == nil) { if picks.isEmpty { dismiss() } else { picks.clear() } }
        .sheet(item: $placing) { question in PlacePicker(question: question) { leave(question.photos) } }
    }

    /// What the details depend on.
    private struct Version: Equatable {
        var library: Int
        var group: MissingPlaces.Group
        var clocks: [String: Double]
    }

    private var isWide: Bool { width > 760 }

    private var found: (group: MissingPlaces.Group, isPlaced: Bool)? {
        let all = library.missing.found
        func first(_ groups: [MissingPlaces.Group]) -> MissingPlaces.Group? {
            groups.first { $0.id == id }
                ?? (photos.isEmpty ? nil : groups.first { !photos.isDisjoint(with: $0.photos) })
        }
        return first(all.groups).map { ($0, false) } ?? first(all.placed).map { ($0, true) }
    }

    @ViewBuilder private func page(_ group: MissingPlaces.Group, isPlaced: Bool) -> some View {
        let days = details?.days ?? []
        SteadyScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                PlacedNote()
                header(group)
                if let details {
                    CameraClock(
                        details: details, isPlaced: isPlaced, isWide: isWide, clocks: $clocks,
                        correctsTimes: $correctsTimes)
                }
                LazyVStack(spacing: 0) {
                    ForEach(days) { day in
                        row(day, isAlone: days.count == 1)
                        if day.id != days.last?.id { Divider() }
                    }
                }
                .card()
            }
            .padding(16)
        }
        .navigationTitle(library.title(of: group))
        #if os(macOS)
            .toolbar {
                if !picks.isEmpty { ToolbarItem { Button("Clear") { picks.clear() }.help("Pick no photos") } }
                ToolbarItemGroup { buttons(group, isPlaced: isPlaced) }
            }
        #else
            .safeAreaInset(edge: .bottom) { bar(group, isPlaced: isPlaced) }
        #endif
    }

    // MARK: The top

    private func header(_ group: MissingPlaces.Group) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title(group)).font(.title2.weight(.semibold))
            Text(([library.facts(about: group)] + cameras(group)).joined(separator: ", ")).font(.callout)
                .foregroundStyle(Design.ink2)
            ForEach(group.suggestion?.reasons ?? [], id: \.self) { reason in
                Label(library.words(for: reason), systemImage: symbol(reason)).font(.callout)
            }
            if !spots.isEmpty {
                if showsMap {
                    SpotsMap(places: spots).frame(height: 240).clipShape(.rect(cornerRadius: 10))
                } else {
                    Button("Show on a Map") { showsMap = true }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Design.accentText)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func title(_ group: MissingPlaces.Group) -> String {
        // With a corrected clock, the photos can be somewhere else.
        let spots = spots
        if clocks.values.contains(where: { $0 != 0 }), let first = spots.first {
            return Words.around(.init(place: first, others: Array(spots.dropFirst())))
        }
        return group.suggestion.map(Words.around) ?? "Unknown place"
    }

    /// Each place of the group once.
    private var spots: [Place] {
        var names: Set<String> = []
        return (details?.days.flatMap(\.places) ?? []).filter { names.insert(Words.place($0)).inserted }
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

    private func row(_ day: MissingGroupDetails.Day, isAlone: Bool) -> some View {
        let isOpen = isAlone || open.contains(day.id)
        let photos = day.photos
        let strip = HStack(spacing: 3) {
            let count = isWide ? max(4, Int((width - 420) / 84)) : 4
            ForEach(0..<count, id: \.self) { place in
                if let photo = photo(place, of: count, from: photos) {
                    ThumbView(photo: photo, radius: 4)
                } else {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
            }
        }
        .accessibilityHidden(true)
        let count = Text(Words.photos(photos.count)).font(.callout).monospacedDigit().foregroundStyle(Design.ink2)
            .lineLimit(1).fixedSize()
        let label = HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(day)).font(.headline)
                if let places = places(day) {
                    Text(places).font(.callout).foregroundStyle(Design.ink2).lineLimit(isWide ? 2 : nil)
                }
                if textSize.isAccessibilitySize { count }
            }
            .multilineTextAlignment(.leading)
            .frame(width: isWide && !isOpen ? 190 : nil, alignment: .leading)
            if isWide, !isOpen { strip } else { Spacer(minLength: 0) }
            if !textSize.isAccessibilitySize {
                ZStack(alignment: .trailing) {
                    // As wide for "7 photos" as for "10 photos", so that the strips end below each other.
                    if isWide {
                        Text(Words.photos(99)).font(.callout).monospacedDigit().lineLimit(1).fixedSize().hidden()
                    }
                    count
                }
            }
            if !isAlone {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Design.ink3).rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PickMark(isPicked: picks.contains(all: photos), name: title(day)) { picks.toggle(all: photos) }
                // A day on its own is always open. A disabled button would be gray.
                if isAlone {
                    label.accessibilityElement(children: .combine)
                } else {
                    Button {
                        withAnimation(.snappy) { if open.remove(day.id) == nil { open.insert(day.id) } }
                    } label: {
                        label
                    }
                    .accessibilityValue(isOpen ? "Open" : "Closed")
                }
            }
            if isOpen {
                ForEach(day.parts) { part in self.part(part, of: day) }
            } else if !isWide {
                Button {
                    withAnimation(.snappy) { _ = open.insert(day.id) }
                } label: {
                    strip
                }.accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    private func title(_ day: MissingGroupDetails.Day) -> String {
        day.day.map(Words.dayAndMonth) ?? "Without a Date"
    }

    private func places(_ day: MissingGroupDetails.Day) -> String? {
        let all = day.places
        guard let first = all.first else { return nil }
        return all.count == 1 ? Words.place(first) : Words.around(.init(place: first, others: Array(all.dropFirst())))
    }

    /// Those that fit come from the whole day.
    private func photo(_ place: Int, of room: Int, from photos: [EntityID]) -> Photo? {
        let count = min(room, photos.count)
        return place < count ? library.index.photos[photos[place * photos.count / count]] : nil
    }

    private func part(_ part: MissingGroupDetails.Part, of day: MissingGroupDetails.Day) -> some View {
        let name = part.place.map(Words.place) ?? "Unknown place"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if day.parts.count > 1 {
                    PickMark(isPicked: picks.contains(all: part.photos), name: name) { picks.toggle(all: part.photos) }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).fontWeight(.semibold)
                    Text(facts(part)).font(.callout).foregroundStyle(Design.ink2)
                }
                .accessibilityElement(children: .combine)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: isWide ? 104 : 78), spacing: 4)], spacing: 4) {
                ForEach(part.shots) { shot in
                    if let photo = library.index.photos[shot.id] { cell(photo, at: shot.time) }
                }
            }
        }
        .padding(.top, 4)
    }

    /// Such as "9:10 – 11:05 AM, 9 photos, up to 8 min apart".
    private func facts(_ part: MissingGroupDetails.Part) -> String {
        let times = part.shots.compactMap(\.time)
        var facts = [Words.photos(part.shots.count)]
        if let first = times.first, let last = times.last { facts.insert(Words.clock(first, to: last), at: 0) }
        if let gap = part.gap { facts.append("up to \(Words.span(gap)) apart") }
        return facts.joined(separator: ", ")
    }

    // MARK: Photos

    /// The mark picks a photo, and the photo opens. Once there's a picked one, the
    /// whole photo picks.
    private func cell(_ photo: Photo, at time: Double?) -> some View {
        let isPicked = picks.contains(photo.id)
        return Button {
            if picks.isEmpty, !Self.holdsShift { show(photo) } else { pick(photo.id) }
        } label: {
            ThumbView(photo: photo, radius: 4)
                .overlay { if isPicked { RoundedRectangle(cornerRadius: 4).strokeBorder(Design.accent, lineWidth: 4) } }
        }
        .accessibilityLabel(time.map(Words.clock) ?? photo.name)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .overlay(alignment: .bottomTrailing) {
            Button {
                pick(photo.id)
            } label: {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(isPicked ? Design.ink : .white, isPicked ? Design.accent : .white)
                    .font(.title3)
                    // White alone is hard to see on a light photo.
                    .background(.black.opacity(0.3), in: .circle)
                    .padding(6)
                    .frame(width: 44, height: 44, alignment: .bottomTrailing)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Pick")
        }
        .contextMenu {
            Button("Open", systemImage: "photo") { show(photo) }
            if !picks.isEmpty {
                Button("Pick Up to Here", systemImage: "checkmark.circle") { extend(to: photo.id) }
            }
        }
    }

    private func pick(_ id: EntityID) { if Self.holdsShift { extend(to: id) } else { picks.toggle(id) } }

    private func extend(to id: EntityID) { picks.extend(to: id, in: details?.days.flatMap(\.photos) ?? []) }

    private static var holdsShift: Bool {
        #if os(macOS)
            NSEvent.modifierFlags.contains(.shift)
        #else
            false
        #endif
    }

    /// Next to a photo are all from that day, also those with a place.
    private func show(_ photo: Photo) {
        let day = photo.taken.map { PhotoDay($0.date, in: $0.timeZone) }
        path.open(.photo(photo.id, day.map { .search(PhotoSearch(dates: PhotoDates($0, $0))) } ?? .all))
    }

    // MARK: Done

    @ViewBuilder private func buttons(_ group: MissingPlaces.Group, isPlaced: Bool) -> some View {
        let photos = chosen(group)
        let isSome = photos.count < group.count
        let count = isSome ? " \(photos.count.formatted())" : ""
        let hasPlaces = !spots.isEmpty
        if isPlaced {
            Button("Remove\(count)") {
                library.send(.setPlace(photos, nil))
                leave(photos)
            }
            .secondInBar()
        }
        Button(hasPlaces ? "Change\(count)…" : "Add Place\(count)…") {
            placing = PlaceQuestion(photos: photos, place: place(of: photos), times: times(photos))
        }
        .secondInBar()
        if !isPlaced, hasPlaces {
            Button {
                confirm(photos)
            } label: {
                // The toolbar would make it white, which is hard to read on the accent.
                Text("Confirm\(count)").foregroundStyle(Design.ink)
            }
            .mainInBar()
            .keyboardShortcut(.defaultAction)
        }
    }

    private func bar(_ group: MissingPlaces.Group, isPlaced: Bool) -> some View {
        VStack(spacing: 8) {
            if !picks.isEmpty {
                Button("Clear \(Words.photos(chosen(group).count))", systemImage: "xmark") { picks.clear() }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(.capsule)
                    .glassEffect()
            }
            HStack(spacing: 8) { buttons(group, isPlaced: isPlaced) }
        }
        // Larger, the words wouldn't fit next to each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        // The photos fade out behind the buttons.
        .background {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Design.background.opacity(0), Design.background], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 32)
                Design.background
            }
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    /// The picked photos, or all when there are none.
    private func chosen(_ group: MissingPlaces.Group) -> [EntityID] {
        let some = group.photos.filter(picks.contains)
        return some.isEmpty ? group.photos : some
    }

    /// The place that the sheet starts with.
    private func place(of photos: [EntityID]) -> Place? {
        let places = details?.places ?? [:]
        return photos.lazy.compactMap { places[$0] }.first
    }

    private func times(_ photos: [EntityID]) -> [EntityID: CaptureDate] {
        guard correctsTimes, let details else { return [:] }
        let wanted = Set(photos)
        return details.times(library.index.photos, clocks: clocks).filter { wanted.contains($0.key) }
    }

    private func confirm(_ photos: [EntityID]) {
        let wanted = Set(photos)
        let places = (details?.places ?? [:]).filter { wanted.contains($0.key) }
        library.missing.confirm(places, times: times(photos), in: library)
        leave(photos)
    }

    /// Goes back once nothing is left of the group.
    private func leave(_ done: [EntityID]) {
        picks.clear()
        if photos.isSubset(of: done) { dismiss() } else { photos.subtract(done) }
    }
}

@MainActor extension Button {
    /// In the Mac's toolbar, buttons look like the system's. Elsewhere they're in a
    /// bar at the bottom.
    @ViewBuilder fileprivate func secondInBar() -> some View {
        #if os(macOS)
            self
        #else
            buttonStyle(SecondButtonStyle(isWide: true))
        #endif
    }

    @ViewBuilder fileprivate func mainInBar() -> some View {
        #if os(macOS)
            buttonStyle(.glassProminent).tint(Design.accent)
        #else
            buttonStyle(MainButtonStyle(isWide: true))
        #endif
    }
}

/// The circle that picks a day or a part of it.
private struct PickMark: View {
    let isPicked: Bool
    let name: String
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isPicked ? Design.accentText : Design.ink3)
                .frame(minWidth: 28, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick \(name)")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Apple's map with a few pins.
private struct SpotsMap: View {
    let places: [Place]

    var body: some View {
        Map(initialPosition: places.count == 1 ? around(places[0]) : .automatic) {
            ForEach(places, id: \.self) { place in
                Marker(Words.place(place), coordinate: point(place)).tint(Design.accent)
            }
        }
        .accessibilityLabel("Map")
    }

    private func point(_ place: Place) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
    }

    private func around(_ place: Place) -> MapCameraPosition {
        .region(MKCoordinateRegion(center: point(place), latitudinalMeters: 20_000, longitudinalMeters: 20_000))
    }
}
