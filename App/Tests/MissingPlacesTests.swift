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

    private func sample() -> LibraryModel {
        LibraryModel(
            SampleLibrary(filled: true, missesPlaces: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
    }

    @Test func nothingHasAPlaceBeforeThePersonConfirms() async throws {
        let library = sample()
        let missing = library.missing
        let following = Task { await library.follow() }
        defer { following.cancel() }
        try await wait { missing.isLoaded }
        #expect(missing.found.certain.contains("photo:lakeside-0") && missing.found.placed.isEmpty)
        #expect(library.index.photos["photo:lakeside-0"]?.place == nil)

        let group = try #require(missing.found.suggested.first)
        let before = missing.found
        #expect(library.title(of: group) == "Hamburg 2007" && group.count == 86)
        #expect(group.suggestion.map(Words.around)?.hasPrefix("Around Hamburg") == true)
        missing.confirm(missing.found.places(of: group), in: library)
        #expect(missing.placed == 86)
        try await wait { missing.found.placed.contains { $0.photos == group.photos } }
        #expect(!missing.found.groups.contains { $0.id == group.id })

        missing.undo(in: library)
        #expect(missing.placed == nil)
        try await wait { missing.found == before }
    }

    @Test func allAreConfirmedOrOnlyTheCertainOnes() async throws {
        let library = sample()
        let missing = library.missing
        let following = Task { await library.follow() }
        defer { following.cancel() }
        try await wait { missing.isLoaded }
        let certain = missing.suggestions(onlyCertain: true)
        let all = missing.suggestions(onlyCertain: false)
        #expect(Set(certain.keys) == missing.found.certain && certain.count < all.count)
        missing.confirm(certain, in: library)
        try await wait { missing.found.certain.isEmpty && !missing.found.suggested.isEmpty }
        #expect(missing.found.placed.reduce(0) { $0 + $1.count } == certain.count)
        missing.confirm(missing.suggestions(onlyCertain: false), in: library)
        try await wait { missing.found.suggested.isEmpty }
        #expect(!missing.found.unknown.isEmpty)
    }

    @Test func words() {
        let library = LibraryModel(
            SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
        #expect(library.words(for: .names("Kopenhagen")) == "Files called “Kopenhagen”")
        #expect(library.words(for: .photos(["photo:gone"])) == "1 photo from around then")
    }
}
