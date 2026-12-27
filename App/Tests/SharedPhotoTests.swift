import CoreTransferable
import Foundation
import GalleryModel
import GallerySample
import Testing
import UniformTypeIdentifiers

@testable import LocalGallery

struct SharedPhotoTests {
    private let library = SampleLibrary(filled: true, render: Renderer.jpeg)

    private func photo(_ name: String, _ kind: Photo.Kind = .image) -> Photo {
        Photo(id: name, name: name, kind: kind, width: 10, height: 10, added: .now)
    }

    private func types(_ photo: Photo) -> [String] {
        let provider = NSItemProvider()
        provider.register(SharedPhoto(photo: photo, library: library))
        return provider.registeredTypeIdentifiers
    }

    /// The file that another app gets when it asks for this type.
    private func file(_ photo: Photo, as type: UTType) async throws -> Data {
        let shared = SharedPhoto(photo: photo, library: library)
        return try await withCheckedThrowingContinuation { done in
            let provider = NSItemProvider()
            provider.register(shared)
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                done.resume(with: data.map { .success($0) } ?? .failure(error ?? CocoaError(.fileReadUnknown)))
            }
        }
    }

    @Test(arguments: [
        ("IMG_1.JPG", "public.jpeg"), ("IMG_1.jpeg", "public.jpeg"), ("IMG_1.HEIC", "public.heic"),
        ("IMG_1.PNG", "public.png"), ("IMG_1.DNG", "com.adobe.raw-image"), ("IMG_1.CR3", "public.image"),
        ("IMG_1", "public.image"),
    ])
    func aPhotoSaysItsOwnType(_ name: String, _ type: String) {
        #expect(types(photo(name)) == [type])
    }

    @Test(arguments: [
        ("IMG_1.MOV", "com.apple.quicktime-movie"), ("IMG_1.mp4", "public.mpeg-4"), ("IMG_1", "public.movie"),
    ])
    func aVideoSaysItsOwnType(_ name: String, _ type: String) {
        #expect(types(photo(name, .video)) == [type])
    }

    @Test func anEditedPhotoSaysTheTypeOfWhatIsShown() {
        var photo = photo("IMG_1.HEIC")
        let author = Author(device: "Mac", deviceKind: .mac, date: .now)
        photo.edits = [
            PhotoEdit(id: "mono", steps: EditSteps(mono: .init()), author: author),
            PhotoEdit(id: "finished", steps: nil, author: author, fileExtension: "png"),
            PhotoEdit(id: "same", steps: nil, author: author),
        ]
        for (edit, type) in [("mono", "public.jpeg"), ("finished", "public.png"), ("same", "public.heic")] {
            photo.shownEdit = edit
            #expect(types(photo) == [type])
        }
        photo.shownEdit = nil
        #expect(types(photo) == ["public.heic"])
    }

    @MainActor @Test func anotherAppGetsAJPEGWhenItAsksForOne() async throws {
        var original = try #require(try await openSample().index.photos["photo:lake"])
        let edited = try await file(original, as: .jpeg)
        #expect(edited.starts(with: [0xFF, 0xD8]))
        original.shownEdit = nil
        let type = SharedPhoto(photo: original, library: library).type
        #expect(try await !file(original, as: type).isEmpty)
    }
}
