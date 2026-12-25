import GalleryModel

/// A search on a screen, and whether it covers the screen.
struct SearchState {
    var search: PhotoSearch
    /// Whether the field is in use. The system says so, and can be told.
    var isPresented: Bool {
        didSet {
            // A list takes the focus from the field, and the page under it stays.
            if isPresented { isOpen = true } else if filter == nil { isOpen = false }
        }
    }
    /// The list that's open.
    var filter: SearchFilter?
    /// Whether the start page shows while there's nothing to search for.
    private var isOpen: Bool

    init(search: PhotoSearch = PhotoSearch(), isPresented: Bool = false) {
        self.search = search
        self.isPresented = isPresented
        isOpen = isPresented
    }

    var isSearching: Bool { isOpen || !search.isEmpty }

    /// Back to the screen as it was.
    mutating func close() {
        filter = nil
        search = PhotoSearch()
        isPresented = false
        // Also when the field had lost the focus before.
        isOpen = false
    }
}
