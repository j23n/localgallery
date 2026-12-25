import GalleryModel

/// Someone, a tag or a time that the typed text may mean.
struct SearchSuggestion: Identifiable {
    enum What: Hashable {
        case person(Person)
        case tag(String)
        case dates(PhotoDates)
    }

    let what: What
    /// The search with it, instead of the text that meant it.
    let search: PhotoSearch

    var id: What { what }
}

extension LibraryModel {
    /// What all of the typed text may mean, or else its last word: `lake ada` finds Ada.
    func suggestions(for search: PhotoSearch) -> [SearchSuggestion] {
        let words = search.text.split(whereSeparator: \.isWhitespace)
        guard let last = words.last else { return [] }
        let whole = suggestions(for: words.joined(separator: " "), rest: "", in: search)
        guard whole.isEmpty, words.count > 1 else { return whole }
        return suggestions(for: String(last), rest: words.dropLast().joined(separator: " "), in: search)
    }

    private func suggestions(for text: String, rest: String, in search: PhotoSearch) -> [SearchSuggestion] {
        var base = search
        base.text = rest
        let people = people(matching: text, without: search.people)
            .filter { !$0.isHidden && index.photosOfPerson[$0.id] != nil }
        let tags = index.choices.tags.filter { !search.tags.contains($0.tag) && $0.fits(text) }
            .sorted { $0.photos > $1.photos }
        let dates = index.months.dates(matching: text).filter { $0 != search.dates }
        return people.prefix(4).map { person in
            var search = base
            search.people.append(person.id)
            return SearchSuggestion(what: .person(person), search: search)
        }
            + tags.prefix(4).map { tag in
                var search = base
                search.tags.append(tag.tag)
                return SearchSuggestion(what: .tag(tag.tag), search: search)
            }
            + dates.prefix(4).map { dates in
                var search = base
                search.dates = dates
                return SearchSuggestion(what: .dates(dates), search: search)
            }
    }
}
