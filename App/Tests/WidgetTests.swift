import Foundation
import GalleryMemories
import GalleryModel
import GallerySample
import GalleryWidgets
import Testing

@testable import LocalGallery

private func openLibrary() async throws -> any Library {
    SampleLibrary(filled: true, render: Renderer.jpeg)
}

private func place() -> WidgetPlace {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    return WidgetPlace(folder: folder.appending(path: "Content"), key: .file(folder.appending(path: "key")))
}

@Test func theWidgetsGetPicturesTheyCanDraw() async throws {
    let library = try await openLibrary()
    var updates = library.updates().makeAsyncIterator()
    let state = try #require(await updates.next())
    let place = place()
    defer { try? FileManager.default.removeItem(at: place.folder.deletingLastPathComponent()) }
    #expect(try await WidgetPublisher.write(state, wanted: .init(choices: ["album:eibsee"]), from: library, to: place))

    let store = try #require(try place.store())
    let content = try #require(store.content())
    #expect(content.photos.keys.sorted() == ["album:eibsee"])
    let photos = try #require(content.photos["album:eibsee"])
    #expect(!photos.isEmpty)
    for photo in photos {
        let data = try store.picture(of: photo)
        #expect(max(try #require(WidgetPicture.image(data)).width, 0) <= WidgetPicture.longestSide)
        // As wide as the medium widget of an iPhone.
        let cropped = try #require(WidgetPicture.cropped(data, toFill: CGSize(width: 364, height: 170)))
        let image = try #require(WidgetPicture.image(cropped))
        let shape = Double(image.width) / Double(image.height), widget = 364.0 / 170
        #expect(abs(shape - widget) < 0.05)
        #expect(Double(image.width * image.height) <= WidgetCrop.mostPixels)
    }
}

@MainActor @Test func aWidgetOpensItsPhotoInItsAlbum() async throws {
    let library = LibraryModel(try await openLibrary(), addressBook: SampleAddressBook())
    let following = Task { await library.follow() }
    while !library.isLoaded { try await Task.sleep(for: .milliseconds(5)) }
    following.cancel()
    let photo = try #require(library.photos(in: .album("album:eibsee")).first?.id)

    #expect(
        library.screens(for: .photos(of: "album:eibsee", photo: photo))
            == [.album("album:eibsee"), .photo(photo, .album("album:eibsee"))])
    #expect(library.screens(for: .photos(of: "favorites", photo: "photo:gone")) == [.grid(.favorites)])
    #expect(library.screens(for: .memory("on/12-23")) == [.memory("on/12-23")])
    #expect(WidgetLink.photos(of: "favorites").section == .collections)
    #expect(WidgetLink.memory("on/12-23").section == .collections)

    // Photos has all photos itself.
    #expect(WidgetLink.photos(of: "all", photo: photo).section == .photos)
    #expect(library.screens(for: .photos(of: "all", photo: photo)) == [.photo(photo, .all)])
    #expect(library.screens(for: .photos(of: "all")).isEmpty)

    let lakes = library.photos(in: .tag("Nature/Lake")).count
    #expect(lakes > 0)
    #expect(library.photos(in: .tag("Nature")).count > lakes)
}

@MainActor @Test func aWidgetWaitsForAnEditorWithChanges() async throws {
    let app = AppModel(source: .sample(.filled)), library = try await openSample()
    let editor = EditorModel(photo: try #require(library.index.photos["photo:lake"]))
    app.link = .photos(of: "all")
    #expect(app.linkToShow == app.link)
    app.editorChanged(editor)
    #expect(app.linkToShow == nil)
    app.editorClosed(editor)
    #expect(app.linkToShow == .photos(of: "all"))
}

@Test func theWidgetsGetTheMemoriesOfAWeek() async throws {
    let library = try await openLibrary()
    var updates = library.updates().makeAsyncIterator()
    let state = try #require(await updates.next())
    let place = place()
    defer { try? FileManager.default.removeItem(at: place.folder.deletingLastPathComponent()) }
    let noon = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 10, day: 10, hour: 12)))
    #expect(
        try await WidgetPublisher.write(state, wanted: .init(memories: true), from: library, to: place, on: noon))

    let content = try #require(try place.store()?.content())
    #expect(content.memories?.count == 7)
    let first = try #require(content.memories(from: noon, count: 1).first?.memory)
    #expect(Memories(state).on(noon).prefix(WidgetMemory.perDay).map(\.id).contains(first.id))
    #expect(!first.title.isEmpty)
}
