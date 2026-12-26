import CoreImage
import Foundation
import GalleryLibrary
import GalleryModel
import Testing

@testable import LocalGallery

/// Pictures of faces, on a library with the app's own reader and renderer.
struct FacePictureTests {
    private static let left = FaceArea(x: 0.1, y: 0.3, width: 0.1, height: 0.15)
    private static let right = FaceArea(x: 0.8, y: 0.3, width: 0.1, height: 0.15)

    /// A library with one photo, red on the left and blue on the right, and a
    /// face on each side.
    private func open(in folder: URL) async throws -> SyncedLibrary {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(
            to: CGRect(x: 0, y: 0, width: 1500, height: 2000))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(
            to: CGRect(x: 1500, y: 0, width: 1500, height: 2000))
        let file = folder.appending(path: "photo.jpg")
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try #require(CIContext().jpegRepresentation(of: red.composited(over: blue), colorSpace: space)).write(to: file)
        let library = try await SyncedLibraryOpener(
            .test(
                profile: "Mac", home: folder, store: nil, defaults: .standard, deviceName: "Mac", deviceKind: .mac,
                reader: SystemMediaReader(), renderer: Renderer.jpeg)
        ).open()
        for try await progress in library.importFiles([file]) { #expect(progress.failed.isEmpty) }
        let photo = try #require(await state(of: library).photos.first)
        try await library.perform(.addFace(photo.id, id: "left", Self.left, .new(id: Person.newID(), name: "Ada")))
        try await library.perform(.addFace(photo.id, id: "right", Self.right, .new(id: Person.newID(), name: "Tom")))
        return library
    }

    private func state(of library: any Library) async throws -> LibraryState {
        try #require(await library.updates().first { _ in true })
    }

    /// The color in the middle: red, green and blue.
    private func color(_ bitmap: Bitmap) throws -> [UInt8] {
        let dot = try #require(bitmap.square(FaceArea(x: 0.45, y: 0.45, width: 0.1, height: 0.1), side: 1))
        let data = try #require(dot.image.dataProvider?.data) as Data
        return Array(data.prefix(3))
    }

    @Test func aFaceIsCutOutOnceAndKept() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try await open(in: folder)
        let shelf = try #require(library.shelf)
        let state = try await state(of: library)
        let photo = try #require(state.photos.first)
        let parts = photo.faces.compactMap { FacePart(photo, $0) }
        #expect(parts.count == 2 && parts.allSatisfy { $0.size == .preview && !shelf.has($0.name) })

        let first = try await FacePictures(library).bitmap(parts[0])
        #expect(first.image.width == FacePictures.side && first.image.height == FacePictures.side)
        let red = try color(first)
        #expect(red[0] > 200 && red[2] < 50)
        await FacePictures.make(parts, from: library, atOnce: 2)
        #expect(parts.allSatisfy { shelf.has($0.name) })

        // Another start of the app reads it back.
        let blue = try color(try await FacePictures(library).bitmap(parts[1]))
        #expect(blue[0] < 50 && blue[2] > 200)
        let kept = try #require(shelf.picture(parts[1].name))
        #expect(kept.count < 20_000)

        // Without its face, a picture goes.
        try await library.perform(.removeFace(photo.id, face: "left"))
        try shelf.keepOnly(FacePictures.names(in: try await self.state(of: library)))
        #expect(!shelf.has(parts[0].name) && shelf.has(parts[1].name))
    }

    @Test func onlyFacesToAskAboutAreMadeAheadOfTime() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var state = try await state(of: try await open(in: folder))
        #expect(FacePictures.asked(in: state).isEmpty)
        let photo = try #require(state.photos.first?.id)
        state.photos[0].faces[0].isGuess = true
        #expect(FacePictures.asked(in: state).map(\.photo) == [photo])
        // It isn't fetched for this.
        state.photos[0].onDevice = [.thumb]
        #expect(FacePictures.asked(in: state).isEmpty)
    }
}
