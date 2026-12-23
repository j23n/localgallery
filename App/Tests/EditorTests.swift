import Foundation
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

/// The sample library, ready to look at.
@MainActor func openSample() async throws -> LibraryModel {
    let opened = try await SampleOpener(startsFilled: true, render: Renderer.jpeg).open()
    let library = LibraryModel(try #require(opened))
    let following = Task { await library.follow() }
    while !library.isLoaded { try await Task.sleep(for: .milliseconds(5)) }
    following.cancel()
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
