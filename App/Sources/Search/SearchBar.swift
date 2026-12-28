import GalleryModel
import SwiftUI

/// The lists that narrow a search down.
enum SearchFilter: CaseIterable, Identifiable {
    case people, tags, dates

    var id: Self { self }

    var title: String {
        switch self {
        case .people: "People"
        case .tags: "Tags"
        case .dates: "Dates"
        }
    }

    var symbol: String {
        switch self {
        case .people: "person.crop.circle"
        case .tags: "tag"
        case .dates: "calendar"
        }
    }
}

/// Below the toolbar while searching: a button for each filter, with what's chosen.
struct SearchBar: View {
    @Environment(LibraryModel.self) private var library
    @Binding var search: PhotoSearch
    /// The one whose list is open.
    @Binding var filter: SearchFilter?
    /// Ends the search. Nil when there's nothing to end.
    let close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(SearchFilter.allCases) { button($0) } }
                    .padding(.leading, 16)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            if let close {
                Button("End Search", systemImage: "xmark.circle.fill", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.title3)
                    .foregroundStyle(Design.ink3)
                    .contentShape(.rect)
                    .help("End Search")
                    .padding(.trailing, 16)
            }
        }
        .padding(.vertical, 8)
        .background(Design.background)
        .overlay(alignment: .bottom) { Design.separator.frame(height: 1) }
    }

    private func button(_ filter: SearchFilter) -> some View {
        let chosen = chosen(filter)
        return Button {
            self.filter = filter
        } label: {
            HStack(spacing: 6) {
                Image(systemName: filter.symbol)
                Text(chosen ?? filter.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Design.ink2)
            }
        }
        .buttonStyle(ChipStyle(isOn: chosen != nil))
        .accessibilityLabel(filter.title)
        .accessibilityValue(chosen ?? "Any")
        .popover(
            isPresented: Binding {
                self.filter == filter
            } set: {
                if !$0, self.filter == filter { self.filter = nil }
            }, arrowEdge: .bottom
        ) {
            Group {
                switch filter {
                case .people: PeopleFilter(search: $search)
                case .tags: TagsFilter(search: $search)
                case .dates: DatesFilter(dates: $search.dates)
                }
            }
            .foregroundStyle(Design.ink)
            .tint(Design.accentText)
            // An iPhone and a narrow iPad window show a sheet instead.
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Design.background)
        }
    }

    private func chosen(_ filter: SearchFilter) -> String? {
        switch filter {
        case .people:
            Self.names(search.people.map { library.index.people[$0]?.name ?? "Someone" }, "people")
        case .tags: Self.names(search.tags.map(TagList.name(of:)), "tags")
        case .dates: search.dates.map(Words.dates)
        }
    }

    private static func names(_ names: [String], _ many: String) -> String? {
        if names.isEmpty { return nil }
        return names.count > 2 ? "\(names.count) \(many)" : names.formatted(.list(type: .and))
    }
}

private struct PeopleFilter: View {
    @Environment(LibraryModel.self) private var library
    @Binding var search: PhotoSearch
    @State private var text = ""

    var body: some View {
        ChoiceList(search: search, text: $text, prompt: "Find a person") { choices in
            // Whoever is on the found photos, so that each choice finds something.
            let people = library.visiblePeople.filter {
                search.people.contains($0.id)
                    || choices.people[$0.id] != nil && (text.isEmpty || $0.isName(for: text))
            }
            ForEach(people) { person in
                ChoiceRow(isOn: search.people.contains(person.id), photos: choices.people[person.id] ?? 0) {
                    search.toggle(person: person.id)
                } label: {
                    PersonPicture(person: person).frame(width: 32, height: 32)
                    Text(person.name)
                }
            }
            if people.isEmpty { NoChoices(text: library.visiblePeople.isEmpty ? "No people yet" : "Nobody found") }
        }
    }
}

private struct TagsFilter: View {
    @Environment(LibraryModel.self) private var library
    @Binding var search: PhotoSearch
    @State private var text = ""

    var body: some View {
        ChoiceList(search: search, text: $text, prompt: "Find a tag") { choices in
            let tags = choices.tags.filter { text.isEmpty || $0.fits(text) || search.tags.contains($0.tag) }
            // The chosen ones stay, also when no photo fits any more.
            let gone = search.tags.filter { tag in !choices.tags.contains { $0.tag == tag } }
            ForEach(gone.map { TagCount(tag: $0, photos: 0) } + tags) { tag in
                ChoiceRow(isOn: search.tags.contains(tag.tag), photos: tag.photos) {
                    search.toggle(tag: tag.tag)
                } label: {
                    // As a tree, or with its whole path among those that fit a text.
                    if text.isEmpty {
                        Text(TagList.name(of: tag.tag))
                            .padding(.leading, CGFloat(tag.tag.count { $0 == "/" }) * 16)
                    } else {
                        Text(Words.tag(tag.tag))
                    }
                }
            }
            if tags.isEmpty, gone.isEmpty {
                NoChoices(text: library.index.choices.tags.isEmpty ? "No tags yet" : "No tag found")
            }
        }
    }
}

/// A field above what's left to choose from.
private struct ChoiceList<Rows: View>: View {
    @Environment(LibraryModel.self) private var library
    let search: PhotoSearch
    @Binding var text: String
    let prompt: String
    @ViewBuilder let rows: (SearchChoices) -> Rows
    /// Nil until they're counted.
    @State private var choices: SearchChoices?

    var body: some View {
        VStack(spacing: 0) {
            TextField(prompt, text: $text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { rows(choices ?? library.index.choices) }
                    .padding(.vertical, 6)
            }
        }
        .frame(minWidth: 300, idealWidth: 300, minHeight: 240, idealHeight: 380)
        .task(id: search) {
            guard !search.isEmpty else {
                choices = nil
                return
            }
            let photos = await library.photos(for: search)
            guard !Task.isCancelled else { return }
            let found = await Task.detached { SearchChoices(photos) }.value
            if !Task.isCancelled { choices = found }
        }
    }
}

private struct ChoiceRow<Content: View>: View {
    let isOn: Bool
    let photos: Int
    let action: () -> Void
    @ViewBuilder let label: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Design.accentText)
                    .opacity(isOn ? 1 : 0)
                    .accessibilityHidden(true)
                label
                Spacer(minLength: 8)
                Text(photos.formatted())
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Design.ink2)
                    .accessibilityLabel(Words.photos(photos))
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    #if os(macOS)
        private static var height: CGFloat { 32 }
    #else
        private static var height: CGFloat { 44 }
    #endif
}

private struct NoChoices: View {
    let text: String

    var body: some View {
        Text(text).foregroundStyle(Design.ink2).frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

/// A year or a month with one click, or any two days.
private struct DatesFilter: View {
    @Environment(LibraryModel.self) private var library
    @Binding var dates: PhotoDates?
    /// The year whose months show.
    @State private var year: Int?

    var body: some View {
        let years = library.index.years
        let year = year ?? dates?.last.year ?? years.first ?? PhotoDay(.now).year
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    step("Earlier Year", "chevron.left", to: years.first { $0 < year })
                    Spacer()
                    Button(String(year)) { choose(.year(year)) }
                        .buttonStyle(ChipStyle(isOn: dates == .year(year)))
                        .help("The whole year")
                    Spacer()
                    step("Later Year", "chevron.right", to: years.last { $0 > year })
                }
                let filled = Set(library.index.months.filter { $0.year == year }.map(\.month))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(1...12, id: \.self) { month in
                        let whole = PhotoDates.month(year, month)
                        Button {
                            choose(whole)
                        } label: {
                            Text(Words.shortMonth(whole.first)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(ChipStyle(isOn: dates == whole))
                        .disabled(!filled.contains(month))
                        .opacity(filled.contains(month) ? 1 : 0.4)
                    }
                }
                Divider()
                DatePicker("From", selection: first, displayedComponents: .date)
                DatePicker("To", selection: last, displayedComponents: .date)
                HStack {
                    Button("Last 30 Days") { choose(.last(days: 30, today: PhotoDay(.now))) }
                    Spacer()
                    Button("Any Date") { dates = nil }.disabled(dates == nil).opacity(dates == nil ? 0.4 : 1)
                }
                .buttonStyle(ChipStyle())
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 320, idealWidth: 320, minHeight: 340, idealHeight: 340)
    }

    /// The same one again takes it off.
    private func choose(_ new: PhotoDates) { dates = dates == new ? nil : new }

    private func step(_ title: String, _ symbol: String, to other: Int?) -> some View {
        Button(title, systemImage: symbol) { year = other }
            .labelStyle(.iconOnly)
            .buttonStyle(ChipStyle())
            .disabled(other == nil)
            .opacity(other == nil ? 0.4 : 1)
    }

    /// The chosen days, or all of them.
    private var shown: PhotoDates {
        let oldest = library.index.months.last.map { PhotoDay($0.year, $0.month, 1) }
        return dates ?? PhotoDates(oldest ?? PhotoDay(.now), PhotoDay(.now))
    }

    // One that goes past the other takes it along.
    private var first: Binding<Date> {
        Binding {
            shown.first.noon()
        } set: {
            let day = PhotoDay($0)
            dates = PhotoDates(day, max(day, shown.last))
        }
    }

    private var last: Binding<Date> {
        Binding {
            shown.last.noon()
        } set: {
            let day = PhotoDay($0)
            dates = PhotoDates(min(day, shown.first), day)
        }
    }
}
