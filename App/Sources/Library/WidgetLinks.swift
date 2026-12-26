import GalleryModel
import GalleryWidgets

extension LibraryModel {
    /// The screens that a click on a widget opens, from the first to the last.
    func screens(for link: WidgetLink) -> [Route] {
        guard case .photos(let choice, let photo) = link else {
            if case .memory(let id) = link { return [.memory(id)] }
            return []
        }
        let list: Route
        let source: PhotoSource
        switch WidgetChoice.kind(of: choice) {
        case .all: (list, source) = (.grid(.all), .all)
        case .favorites: (list, source) = (.grid(.favorites), .favorites)
        case .album: (list, source) = (.album(choice), .album(choice))
        case .person: (list, source) = (.person(choice), .person(choice))
        case .tag:
            source = .tag(WidgetChoice.tag(of: choice) ?? "")
            list = .grid(source)
        }
        // It may have been deleted since the widget was drawn.
        guard let photo, unsorted(in: source).contains(where: { $0.id == photo }) else { return [list] }
        return [list, .photo(photo, source)]
    }
}
