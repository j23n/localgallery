#if canImport(FileProvider)
    import FileProvider
    import Foundation
    import GalleryModel
    import GallerySealed
    import Testing

    @testable import GalleryFiles

    /// The files of some photos, and the extension that shows them.
    private final class Place {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let store: FilesStore
        let provider: FilesProvider

        init() throws {
            let store = FilesStore(folder: root.appending(path: "Content"), key: SealedKey.new())
            let temporary = root.appending(path: "Temporary")
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            self.store = store
            provider = FilesProvider(store: { store }, temporary: { temporary })
        }

        func write(_ count: Int, from first: Int = 0) async throws {
            let photos = (first..<first + count).map { number in
                Photo(
                    id: "photo:\(number)", name: "\(number).jpg", width: 1, height: 1,
                    added: Date(timeIntervalSince1970: Double(number)), isFavorite: number == 0)
            }
            try await store.write(FilesPlan(LibraryState(photos: photos))) { photo in
                let file = self.root.appending(path: photo.name)
                try Data(photo.id.utf8).write(to: file)
                return FilesStore.Copy(file: file, picture: Data("small".utf8))
            } release: { _ in
            } changed: {
            }
        }

        func list(_ container: NSFileProviderItemIdentifier) throws -> [NSFileProviderItem] {
            let enumerator = try provider.enumerator(for: container, request: NSFileProviderRequest())
            let observer = Observer()
            observer.next = NSFileProviderPage(NSFileProviderPage.initialPageSortedByName as Data)
            while let page = observer.next {
                observer.next = nil
                enumerator.enumerateItems(for: observer, startingAt: page)
            }
            if let error = observer.error { throw error }
            return observer.items
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    private final class Observer: NSObject, NSFileProviderEnumerationObserver, NSFileProviderChangeObserver {
        var items: [NSFileProviderItem] = []
        var gone: [String] = []
        var next: NSFileProviderPage?
        var anchor: NSFileProviderSyncAnchor?
        var error: (any Error)?

        func didEnumerate(_ updatedItems: [any NSFileProviderItemProtocol]) { items += updatedItems }
        func finishEnumerating(upTo nextPage: NSFileProviderPage?) { next = nextPage }
        func didUpdate(_ updatedItems: [any NSFileProviderItemProtocol]) { items += updatedItems }
        func didDeleteItems(withIdentifiers deletedItemIdentifiers: [NSFileProviderItemIdentifier]) {
            gone += deletedItemIdentifiers.map(\.rawValue)
        }
        func finishEnumeratingChanges(upTo anchor: NSFileProviderSyncAnchor, moreComing: Bool) { self.anchor = anchor }
        func finishEnumeratingWithError(_ error: any Error) { self.error = error }
    }

    @Test func theFilesAppListsTheFolders() async throws {
        let place = try Place()
        try await place.write(100)
        #expect(try place.list(.rootContainer).map(\.filename) == ["Recents", "Favorites"])
        let recents = try place.list(.init("recents"))
        #expect(recents.count == 100)
        #expect(recents.allSatisfy { $0.parentItemIdentifier.rawValue == "recents" && $0.contentType == .jpeg })
        #expect(try place.list(.init("favorites")).map(\.filename) == ["0.jpg"])
        #expect(try place.list(.workingSet).count == 103)
        #expect(throws: (any Error).self) { try place.list(.trashContainer) }
    }

    @Test func theFilesAppLearnsWhatChanged() async throws {
        let place = try Place()
        try await place.write(2)
        let enumerator = try #require(
            place.provider.enumerator(for: .workingSet, request: NSFileProviderRequest()) as? FilesEnumerator)
        var anchor: NSFileProviderSyncAnchor?
        enumerator.currentSyncAnchor { anchor = $0 }
        try await place.write(2, from: 1)
        let observer = Observer()
        enumerator.enumerateChanges(for: observer, from: try #require(anchor))
        #expect(observer.items.map(\.itemIdentifier.rawValue) == ["recents/photo:2"])
        #expect(Set(observer.gone) == ["recents/photo:0", "favorites/photo:0"])
        #expect(observer.anchor != nil && observer.anchor != anchor)

        enumerator.enumerateChanges(for: observer, from: NSFileProviderSyncAnchor(Data("old".utf8)))
        #expect((observer.error as? NSFileProviderError)?.code == .syncAnchorExpired)
    }

    @Test func anotherAppGetsTheFile() async throws {
        let place = try Place()
        try await place.write(1)
        var file: URL?, item: NSFileProviderItem?
        _ = place.provider.fetchContents(
            for: .init("recents/photo:0"), version: nil, request: NSFileProviderRequest()
        ) { url, provided, _ in
            file = url
            item = provided
        }
        #expect(try Data(contentsOf: try #require(file)) == Data("photo:0".utf8))
        #expect(item?.filename == "0.jpg")
        #expect((item?.documentSize ?? nil)?.intValue == 7)

        var picture: Data?
        _ = place.provider.fetchThumbnails(for: [.init("recents/photo:0")], requestedSize: .zero) { _, data, _ in
            picture = data
        } completionHandler: { _ in
        }
        #expect(picture == Data("small".utf8))

        var failure: (any Error)?
        _ = place.provider.fetchContents(
            for: .init("recents/photo:9"), version: nil, request: NSFileProviderRequest()
        ) { failure = $2 }
        #expect((failure as? NSFileProviderError)?.code == .noSuchItem)
    }

    @Test func nothingInTheFilesAppChangesTheLibrary() async throws {
        let place = try Place()
        try await place.write(1)
        let item = try #require(try place.list(.init("recents")).first)
        #expect(item.capabilities == .allowsReading)
        let version = try #require(item.itemVersion ?? nil)
        var failure: (any Error)?
        _ = place.provider.deleteItem(
            identifier: item.itemIdentifier, baseVersion: version, options: [], request: NSFileProviderRequest()
        ) { failure = $0 }
        #expect((failure as? NSFileProviderError)?.code == .deletionRejected)
        #expect(try place.list(.init("recents")).count == 1)
    }

    @Test func theFilesAppWaitsForTheApp() throws {
        let place = try Place()
        #expect(throws: NSFileProviderError(.serverUnreachable)) { try place.list(.init("recents")) }
    }
#endif
