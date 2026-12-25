import CoreImage
import Foundation
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

/// The sample library, ready to look at.
@MainActor func openSample() async throws -> LibraryModel {
    let library = LibraryModel(
        SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
    let following = Task { await library.follow() }
    while !library.isLoaded { try await Task.sleep(for: .milliseconds(5)) }
    following.cancel()
    await library.contacts.read()
    return library
}

@MainActor @Test func theEditorGoesOnWithTheStepsThatShow() async throws {
    let library = try await openSample()
    let editor = EditorModel(photo: try #require(library.index.photos["photo:lake"]))
    #expect(editor.base == nil)
    #expect(editor.steps.mono != nil)
    #expect(!editor.isChanged)
}

@MainActor @Test func aFinishedPictureBecomesTheBase() async throws {
    let library = try await openSample()
    let editor = EditorModel(photo: try #require(library.index.photos["photo:lavender"]))
    #expect(editor.base == "lavender-photos")
    #expect(editor.steps.isEmpty)
}

@MainActor @Test func everyEditOfTheSampleDraws() async throws {
    let library = try await openSample()
    for photo in library.state.photos where !photo.edits.isEmpty {
        for edit in photo.edits {
            let bitmap = try await library.pictures.bitmap(PictureKey(photo.id, edit: edit.id, size: .thumb))
            #expect(max(bitmap.image.width, bitmap.image.height) <= 400)
        }
    }
}

@MainActor @Test func thePictureOfAFolderComesFromItsAlbums() async throws {
    let library = try await openSample()
    let trips = try #require(library.index.albums["album:trips"])
    #expect(library.cover(of: trips)?.id == "photo:lakepink")
}

@MainActor @Test func aFolderShowsThePhotosOfAllAlbumsInIt() async throws {
    let library = try await openSample()
    let albums = ["album:eibsee", "album:north-sea"].flatMap { library.photos(in: .album($0)) }
    let photos = library.photos(in: .album("album:trips"))
    #expect(!photos.isEmpty)
    #expect(photos == library.index.grid.filter(albums.contains))
    #expect(library.photos(in: .album("album:coast")).count == library.photos(in: .album("album:north-sea")).count)
}

/// A file with this many pixels.
private func file(width: Int, height: Int) throws -> URL {
    let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
    let image = CIImage(color: .init(red: 0.2, green: 0.4, blue: 0.6))
        .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    let data = CIContext().jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB())
    try #require(data).write(to: url)
    return url
}

@Test func zoomingInShowsMorePixelsThanThePreview() async throws {
    let url = try file(width: 4000, height: 3000)
    defer { try? FileManager.default.removeItem(at: url) }
    let whole = try #require(await SharpPicture.draw(url, steps: nil))
    #expect(whole.image.width == 4000)
    let half = EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 1), mono: .init())
    let cropped = try #require(await SharpPicture.draw(url, steps: half))
    #expect(cropped.image.width == 2000)
    #expect(cropped.image.height == 3000)
}
