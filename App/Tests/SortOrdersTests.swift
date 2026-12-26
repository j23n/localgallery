import Foundation
import GalleryModel
import Testing

@testable import LocalGallery

@MainActor @Test func aScreenAndThePhotoOnItShareAnOrder() async throws {
    let library = try await openSample()
    let start = library.photos(in: .all)
    #expect(start == library.index.grid && library.order(of: .all) == .newestFirst)

    library.setOrder(PhotoOrder(.size), of: .all)
    let sizes = library.photos(in: .all).map(\.originalBytes)
    #expect(sizes == sizes.sorted(by: >))
    // Other screens keep theirs.
    #expect(library.order(of: .favorites) == .newestFirst)
    library.setOrder(.newestFirst, of: .all)
    #expect(library.photos(in: .all) == start)
}

@MainActor @Test func onlyAnAlbumHasAnOrderOfItsOwn() async throws {
    let library = try await openSample()
    let album = PhotoSource.album("album:eibsee"), folder = PhotoSource.album("album:trips")
    #expect(library.sortKeys(for: album).first == .album && !library.sortKeys(for: folder).contains(.album))
    #expect(library.photos(in: album).map(\.id) == library.index.albums["album:eibsee"]?.photos)
    #expect(library.order(of: folder) == .newestFirst)

    library.setOrder(PhotoOrder(.taken, isAscending: true), of: album)
    let dates = library.photos(in: album).map(\.sortDate)
    #expect(dates == dates.sorted())
    #expect(library.order(of: .album("album:north-sea")) == PhotoOrder(.album))
}

@MainActor @Test func ordersStayOnTheDevice() throws {
    let name = "test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let orders = SortOrders(defaults)
    orders[.person("person:lena")] = PhotoOrder(.name)
    orders[.tag("Nature")] = PhotoOrder(.size, isAscending: true)
    orders.similar = .most

    let again = SortOrders(defaults)
    #expect(again[.person("person:lena")] == PhotoOrder(.name) && again[.person("person:tom")] == nil)
    // All tags share one, and no tag is written down.
    #expect(again[.tag("Animals")] == PhotoOrder(.size, isAscending: true))
    #expect(again.similar == .most)
    again[.tag("Animals")] = nil
    #expect(SortOrders(defaults)[.tag("Nature")] == nil)
}
