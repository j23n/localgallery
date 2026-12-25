import GalleryModel
import SwiftUI

extension View {
    /// Adds the toolbar's field that searches the whole library, on iPad and Mac.
    /// An iPhone has a tab for it.
    @ViewBuilder func searchesLibrary(_ isOn: Bool = true) -> some View {
        if isOn, LibraryView.hasSidebar { modifier(LibrarySearch()) } else { self }
    }
}

/// The search in an iPhone's tab bar.
struct SearchTab: View {
    var body: some View {
        Design.background.ignoresSafeArea()
            .navigationTitle("Search")
            .modifier(LibrarySearch(isTab: true))
    }
}

/// A field for text and buttons for people, tags and dates. While they're in use,
/// what they find covers the screen they're on.
private struct LibrarySearch: ViewModifier {
    /// Whether there's nothing but the search on the screen.
    var isTab = false

    @State private var search = Launch.search
    /// Whether the field is in use. The system says so.
    @State private var isPresented = Launch.startsSearch
    /// Whether the start page is over the screen. A list of people takes the
    /// focus from the field, and the page has to stay then.
    @State private var isOpen = Launch.startsSearch
    /// The list that's open.
    @State private var filter: SearchFilter?

    func body(content: Content) -> some View {
        Group {
            if !search.isEmpty {
                SearchResults(search: $search)
            } else {
                content.overlay {
                    if isSearching { SearchStart(search: $search) }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Out here, a list stays open while the results come and go.
            if isSearching {
                SearchBar(search: $search, filter: $filter, close: isTab && search.isEmpty ? nil : close)
            }
        }
        .searchable(text: $search.text, isPresented: $isPresented, placement: placement, prompt: "Search")
        .onChange(of: isPresented) {
            if isPresented { isOpen = true } else if filter == nil { isOpen = false }
        }
        .focusedSceneValue(\.isSearching, $isPresented)
    }

    private var isSearching: Bool { isTab || isOpen || !search.isEmpty }

    private var placement: SearchFieldPlacement {
        #if os(iOS)
            // By itself, iOS 27 shows no field in the search tab.
            isTab ? .navigationBarDrawer(displayMode: .always) : .toolbar
        #else
            .toolbar
        #endif
    }

    private func close() {
        filter = nil
        search = PhotoSearch()
        isPresented = false
        isOpen = false
    }
}

/// The photos that a search found.
private struct SearchResults: View {
    @Environment(LibraryModel.self) private var library
    @Binding var search: PhotoSearch
    @State private var selection: Set<EntityID>?

    var body: some View {
        let photos = library.photos(in: .search(search))
        let suggestions = library.suggestions(for: search)
        PhotoGrid(
            blocks: [GridBlock(id: "found", title: nil, photos: photos)], source: .search(search), selection: $selection
        ) {
            if !suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(suggestions) { suggestion in
                            Button { search = suggestion.search } label: { SuggestionLabel(what: suggestion.what) }
                        }
                    }
                    .buttonStyle(ChipStyle())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.never)
            }
        }
        .overlay {
            if photos.isEmpty {
                ContentUnavailableView(
                    "No photos found", systemImage: "magnifyingglass",
                    description: Text(search.hasFilters ? "Try it with fewer filters." : "Try another word."))
            }
        }
        .foregroundStyle(Design.ink)
        .navigationTitle("Search")
        .navigationSubtitle(Words.photos(photos.count))
        .selecting($selection, in: .search(search), isEmpty: photos.isEmpty)
        .onChange(of: search) { selection = nil }
    }
}

private struct SuggestionLabel: View {
    let what: SearchSuggestion.What

    var body: some View {
        switch what {
        case .person(let person):
            HStack(spacing: 6) {
                PersonPicture(person: person).frame(width: 22, height: 22)
                Text(person.name)
            }
        case .tag(let tag): Label(Words.tag(tag), systemImage: "tag")
        case .dates(let dates): Label(Words.dates(dates), systemImage: "calendar")
        }
    }
}

/// What to start from before there's a search: faces, tags and years.
private struct SearchStart: View {
    @Environment(LibraryModel.self) private var library
    @Binding var search: PhotoSearch

    var body: some View {
        let people = library.visiblePeople.prefix(20)
        let tags = library.index.choices.mainTags(16)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !people.isEmpty {
                    section("People") {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(people) { person in
                                    Button { search.toggle(person: person.id) } label: { face(person) }
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16)
                        }
                        .scrollIndicators(.never)
                    }
                }
                if !tags.isEmpty {
                    section("Tags") {
                        ChipRows {
                            ForEach(tags) { tag in
                                Button(Words.lastTag(tag.tag)) { search.toggle(tag: tag.tag) }
                                    .help(Words.tag(tag.tag))
                            }
                        }
                        .buttonStyle(ChipStyle())
                        .padding(.horizontal, 16)
                    }
                }
                if !library.index.grid.isEmpty {
                    section("Dates") {
                        ChipRows {
                            Button("Last 30 Days") { search.dates = .last(days: 30, today: PhotoDay(.now)) }
                            ForEach(library.index.years.prefix(12), id: \.self) { year in
                                Button(String(year)) { search.dates = .year(year) }
                            }
                        }
                        .buttonStyle(ChipStyle())
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Design.ink)
        .background(Design.background)
        .overlay {
            if library.isLoaded, library.index.grid.isEmpty {
                ContentUnavailableView("No photos to search yet", systemImage: "magnifyingglass")
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func face(_ person: Person) -> some View {
        VStack(spacing: 6) {
            PersonPicture(person: person).frame(width: 68, height: 68)
            Text(person.name).font(.caption).lineLimit(1)
        }
        .frame(width: 76)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A small button for one thing to search for.
struct ChipStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(Design.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: Self.height)
            .background(isOn ? Design.accent.opacity(0.45) : Design.grouped, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }

    #if os(macOS)
        private static let height: CGFloat = 28
    #else
        private static let height: CGFloat = 36
    #endif
}

/// Puts views next to each other, and goes on in a new row where one doesn't fit.
struct ChipRows: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                proposal: ProposedViewSize(place.size))
        }
    }

    private func places(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += height + spacing
                height = 0
            }
            defer { x += size.width + spacing }
            height = max(height, size.height)
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

extension FocusedValues {
    /// Whether the search field of the window in front is in use.
    @Entry var isSearching: Binding<Bool>?
}

/// Puts the cursor into the search field.
struct SearchCommand: View {
    @FocusedBinding(\.isSearching) private var isSearching

    var body: some View {
        Button("Search") { isSearching = true }
            .keyboardShortcut("f")
            .disabled(isSearching == nil)
    }
}
