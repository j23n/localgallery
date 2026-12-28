import GalleryModel
import GalleryPlaces

/// Looks through all photos beside the screens. In a large library that takes
/// too long to do it while a screen waits.
@MainActor
final class Searcher {
    /// What it looks through, for one version of the library.
    private var texts: (version: Int, made: Task<SearchTexts, Never>)?
    /// What it found last. A photo that's open over the results pages through
    /// them, in more than one window.
    private var last: [Found] = []

    private struct Found {
        var search: PhotoSearch
        var version: Int
        var photos: [Photo]
        /// Whether they were found in an earlier version.
        var isOutdated = false
    }

    /// The library changed, and what it looks through is large.
    func forgetTexts() { texts = nil }

    /// Gets ready for the first search.
    func prepare(_ index: LibraryIndex, version: Int) async { _ = await texts(of: index, version).value }

    func find(_ search: PhotoSearch, in index: LibraryIndex, version: Int) async -> [Photo] {
        if let known = last.first(where: { $0.search == search && $0.version == version && !$0.isOutdated }) { return known.photos }
        let texts = texts(of: index, version)
        let photos = await Task.detached { await texts.value.found(search) }.value
        // The person typed on.
        if !Task.isCancelled { keep(Found(search: search, version: version, photos: photos)) }
        return photos
    }

    /// The same at once. After a change to the library, these are the photos
    /// that were found before it, so that none goes away under a photo that's open.
    func photos(for search: PhotoSearch, in index: LibraryIndex, version: Int) -> [Photo] {
        let known = last.first { $0.search == search }
        if let known, known.version == version { return known.photos }
        let photos = known?.photos.compactMap { index.photos[$0.id] }.browsable ?? Self.texts(of: index).found(search)
        keep(Found(search: search, version: version, photos: photos, isOutdated: known != nil))
        return photos
    }

    private func keep(_ found: Found) { last = [found] + last.filter { $0.search != found.search }.prefix(1) }

    private func texts(of index: LibraryIndex, _ version: Int) -> Task<SearchTexts, Never> {
        if let texts, texts.version == version { return texts.made }
        let made = Task.detached { Self.texts(of: index) }
        texts = (version, made)
        return made
    }

    private nonisolated static func texts(of index: LibraryIndex) -> SearchTexts {
        SearchTexts(index.grid, people: index.names, placeName: PlaceNames.shared.searchText)
    }
}

/// What a search found, with what else its text may mean.
struct FoundPhotos {
    /// What it depends on.
    struct Key: Hashable {
        var search: PhotoSearch
        var order: PhotoOrder
        /// The library's.
        var version: Int
    }

    var search: PhotoSearch
    var photos: [Photo]
    var suggestions: [SearchSuggestion]
}

extension LibraryModel {
    func prepareSearch() async { await searcher.prepare(index, version: version) }

    /// The photos that a search finds, newest first.
    func photos(for search: PhotoSearch) async -> [Photo] {
        await searcher.find(search, in: index, version: version)
    }

    func find(_ key: FoundPhotos.Key) async -> FoundPhotos {
        var photos = await photos(for: key.search)
        if key.order != startingOrder(of: .search(key.search)), !Task.isCancelled {
            photos = await orders.sortAhead(photos, by: key.order)
        }
        return FoundPhotos(search: key.search, photos: photos, suggestions: suggestions(for: key.search))
    }
}
