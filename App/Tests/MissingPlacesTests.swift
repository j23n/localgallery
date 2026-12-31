import Foundation
import GalleryModel
import GalleryPlaces
import GallerySample
import Testing

@testable import LocalGallery

@MainActor @Suite struct MissingPlacesTests {
    private func wait(until isTrue: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(20)
        while !isTrue(), Date.now < end { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isTrue())
    }

    @Test func certainPlacesFillInAndGroupsWait() async throws {
        let sample = SampleLibrary(filled: true, missesPlaces: true, render: Renderer.jpeg)
        let library = LibraryModel(sample, addressBook: SampleAddressBook())
        let following = Task { await library.follow() }
        defer { following.cancel() }

        // Nothing is written before the library is open.
        try await wait { library.missing.isLoaded }
        let certain = library.missing.found.certain
        #expect(certain["photo:lakeside-0"] != nil && library.missing.found.placed.isEmpty)
        library.missing.fillIn(sample, pause: .milliseconds(10))
        try await wait { library.missing.found.certain.isEmpty && !library.missing.found.placed.isEmpty }
        #expect(library.index.photos["photo:lakeside-0"]?.placeOrigin == .nearby)

        let group = try #require(library.missing.found.suggested.first)
        #expect(library.title(of: group) == "Hamburg 2007" && group.count == 86)
        let place = try #require(group.suggestion?.place)
        #expect(Words.around(place).hasPrefix("Around Hamburg"))
        #expect(await library.perform(.setPlace(group.photos, place)))
        try await wait { library.missing.found.placed.contains { $0.photos.contains(group.id) } }
        #expect(!library.missing.found.groups.contains { $0.id == group.id })

        // What the person takes away doesn't come back.
        #expect(await library.perform(.setPlace(["photo:lakeside-0"], nil)))
        try await wait { library.missing.found.unknown.contains { $0.photos.contains("photo:lakeside-0") } }
        #expect(library.missing.found.certain.isEmpty)
    }

    @Test func reasonsInWords() {
        let library = LibraryModel(SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
        #expect(library.words(for: .names("Kopenhagen")) == "Files called “Kopenhagen”")
        #expect(library.words(for: .photos(["photo:gone"])) == "1 photo from around then")
    }
}
