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
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Design.background.ignoresSafeArea()
            .navigationTitle("Search")
            // As with results, or the field moves when they come.
            .navigationSubtitle(library.isLoaded ? Words.photos(library.index.grid.count) : " ")
            .modifier(LibrarySearch(isTab: true))
    }
}

extension View {
    /// - Parameter blursPhotos: whether what scrolls under the bar fades out, up
    ///   to the top of the screen. Otherwise, the bar needs a background.
    @ViewBuilder fileprivate func topBar(blursPhotos: Bool, @ViewBuilder bar: () -> some View) -> some View {
        if blursPhotos {
            safeAreaBar(edge: .top, spacing: 0, content: bar)
        } else {
            safeAreaInset(edge: .top, spacing: 0, content: bar)
        }
    }
}

/// A field for text and buttons for people, tags and dates. While they're in use,
/// what they find covers the screen they're on.
private struct LibrarySearch: ViewModifier {
    /// Whether there's nothing but the search on the screen.
    var isTab = false

    @Environment(LibraryModel.self) private var library
    /// What shows, also while the photos for a newer text are looked for. Until
    /// the first ones are there, the start page stays.
    @State private var found: FoundPhotos?
    @State private var state = SearchState(search: Launch.search, isPresented: Launch.startsSearch)
    /// Whether the cursor is in the field.
    @FocusState private var isTyping: Bool

    func body(content: Content) -> some View {
        Group {
            if let found, !state.search.isEmpty {
                SearchResults(search: $state.search, found: found, isTyping: $isTyping)
            } else {
                content.overlay {
                    if isSearching { SearchStart(search: $state.search) }
                }
            }
        }
        .topBar(blursPhotos: isTab) {
            // Out here, a list stays open while the results come and go.
            if isSearching {
                // In the tab, the field has its own cross for the text.
                SearchBar(
                    search: $state.search, filter: $state.filter,
                    close: isTab && !state.search.hasFilters ? nil : { state.close() }
                )
                // In the tab, the large title is above the field, as in the other
                // tabs. It scrolls with the photos, so a color up there hides it.
                .background(isTab ? .clear : Design.background)
                // Elsewhere, it would keep its room above the bar, but not show there.
                .inlineTitle(!isTab)
            }
        }
        .searchable(
            text: $state.search.text, isPresented: $state.isPresented, placement: placement, prompt: "Search"
        )
        .searchFocused($isTyping)
        .focusedSceneValue(\.isSearching, typing)
        .task(id: wanted) {
            guard let wanted else {
                found = nil
                return
            }
            let new = await library.find(wanted)
            if !Task.isCancelled { found = new }
        }
    }

    /// Puts the cursor into the field, also when the search is open without it.
    private var typing: Binding<Bool> {
        Binding {
            state.isPresented
        } set: {
            state.isPresented = $0
            isTyping = $0
        }
    }

    /// Nil while there's nothing to look for.
    private var wanted: FoundPhotos.Key? {
        let search = state.search
        if search.isEmpty { return nil }
        return FoundPhotos.Key(search: search, order: library.order(of: .search(search)), version: library.version)
    }

    private var isSearching: Bool { isTab || state.isSearching }

    private var placement: SearchFieldPlacement {
        #if os(iOS)
            // By itself, iOS 27 shows no field in the search tab.
            isTab ? .navigationBarDrawer(displayMode: .always) : .toolbar
        #else
            .toolbar
        #endif
    }
}

/// The photos that a search found.
private struct SearchResults: View {
    @Binding var search: PhotoSearch
    let found: FoundPhotos
    let isTyping: FocusState<Bool>.Binding
    @State private var selection: Set<EntityID>?

    var body: some View {
        let photos = found.photos, source = PhotoSource.search(found.search)
        PhotoGrid(
            blocks: [GridBlock(id: "found", title: nil, photos: photos)], source: source, selection: $selection
        ) {
            if !found.suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(found.suggestions) { suggestion in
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
                    description: Text(found.search.hasFilters ? "Try it with fewer filters." : "Try another word."))
            }
        }
        .foregroundStyle(Design.ink)
        .navigationTitle("Search")
        .navigationSubtitle(Words.photos(photos.count))
        .selecting($selection, in: source, isEmpty: photos.isEmpty)
        .onChange(of: search) { selection = nil }
        #if os(macOS)
            // Or Esc closes the search instead of canceling the selection.
            .onChange(of: selection != nil) { if selection != nil { isTyping.wrappedValue = false } }
        #endif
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
                        Flow(spacing: 8) {
                            ForEach(tags) { tag in
                                Button(TagList.name(of: tag.tag)) { search.toggle(tag: tag.tag) }
                                    .help(Words.tag(tag.tag))
                            }
                        }
                        .buttonStyle(ChipStyle())
                        .padding(.horizontal, 16)
                    }
                }
                if !library.index.grid.isEmpty {
                    section("Dates") {
                        Flow(spacing: 8) {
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
            .padding(.top, 16)
            // The last buttons can scroll out from under the progress bar.
            .padding(.bottom, 88)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Design.ink)
        .background(Design.background)
        // So that the first letter finds something right away.
        .task { await library.prepareSearch() }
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
