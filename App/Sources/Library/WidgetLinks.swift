import GalleryModel
import GalleryWidgets

extension WidgetLink {
    /// The section that the link leads to.
    var section: LibraryView.Section {
        if case .photos(let choice, _) = self, WidgetChoice.kind(of: choice) == .all { .photos } else { .collections }
    }
}

extension LibraryModel {
    /// The screens that a link opens over its section, from the first to the last.
    func screens(for link: WidgetLink) -> [Route] {
        let choice: WidgetChoice.ID, photo: EntityID?
        switch link {
        case .photos(let of, let first): (choice, photo) = (of, first)
        case .memory(let id): return [.memory(id)]
        case .inPeople(let id):
            let people = inPeople.book.linked(to: id, in: state.people)
            // All people when nobody has the link, or several do.
            return people.count == 1 ? [.person(people[0].id)] : [.people]
        }
        /// Empty when the section has the photos itself.
        let list: [Route]
        let source: PhotoSource
        switch WidgetChoice.kind(of: choice) {
        case .all: (list, source) = ([], .all)
        case .favorites: (list, source) = ([.grid(.favorites)], .favorites)
        case .album: (list, source) = ([.album(choice)], .album(choice))
        case .person: (list, source) = ([.person(choice)], .person(choice))
        case .tag:
            source = .tag(WidgetChoice.tag(of: choice) ?? "")
            list = [.grid(source)]
        }
        // It may have been deleted since the widget was drawn.
        guard let photo, unsorted(in: source).contains(where: { $0.id == photo }) else { return list }
        return list + [.photo(photo, source)]
    }
}
