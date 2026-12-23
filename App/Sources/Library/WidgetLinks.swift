import GalleryModel
import GalleryWidgets

extension LibraryModel {
    /// The screens that a click on a widget opens, from the first to the last.
    func screens(for link: WidgetLink) -> [Route] {
        let list: Route
        let source: PhotoSource
        switch WidgetChoice.kind(of: link.choice) {
        case .all: (list, source) = (.grid(.all), .all)
        case .favorites: (list, source) = (.grid(.favorites), .favorites)
        case .album: (list, source) = (.album(link.choice), .album(link.choice))
        case .person: (list, source) = (.person(link.choice), .person(link.choice))
        case .tag:
            source = .tag(WidgetChoice.tag(of: link.choice) ?? "")
            list = .grid(source)
        }
        // It may have been deleted since the widget was drawn.
        guard let photo = link.photo, photos(in: source).contains(where: { $0.id == photo }) else { return [list] }
        return [list, .photo(photo, source)]
    }
}
