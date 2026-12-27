import GalleryModel
import GalleryWidgets

extension WidgetLink {
    /// The section that a click on a widget leads to.
    var section: LibraryView.Section {
        if case .photos(let choice, _) = self, WidgetChoice.kind(of: choice) == .all { .photos } else { .collections }
    }
}

extension LibraryModel {
    /// The screens that a click on a widget opens over the link's section, from
    /// the first to the last.
    func screens(for link: WidgetLink) -> [Route] {
        guard case .photos(let choice, let photo) = link else {
            if case .memory(let id) = link { return [.memory(id)] }
            return []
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
