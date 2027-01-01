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

    /// The camera was two hours behind, in another time zone than the phone.
    @Test func aCorrectedClockAlsoCorrectsTheTimes() async throws {
        let library = sample()
        let missing = library.missing
        let following = Task { await library.follow() }
        defer { following.cancel() }
        try await wait { missing.isLoaded }
        let group = try #require(missing.found.groups.first { $0.photos.contains("photo:dscf-3") })
        let clocks = ["FUJIFILM X-T3": 7200.0]
        let old = library.index.photos["photo:dscf-3"]?.taken
        let details = MissingGroupDetails(
            group, in: missing.found, photos: library.index.photos, clocks: clocks)
        missing.confirm(
            details.places, times: details.times(library.index.photos, clocks: clocks), in: library)
        let phone = try #require(library.index.photos["photo:phone-2"])
        try await wait { library.index.photos["photo:dscf-3"]?.taken == phone.taken }
        #expect(library.index.photos["photo:dscf-3"]?.place == phone.place)
        missing.undo(in: library)
        try await wait { library.index.photos["photo:dscf-3"]?.taken == old }
        #expect(library.index.photos["photo:dscf-3"]?.place == nil)
    }

    @Test func picksARange() {
        var picks = PhotoPicks()
        let all = ["a", "b", "c", "d", "e"]
        picks.toggle("d")
        picks.extend(to: "b", in: all)
        #expect(picks.ids == ["b", "c", "d"])
        picks.toggle("c")
        #expect(picks.ids == ["b", "d"] && !picks.contains(all: ["b", "c"]))
        picks.toggle(all: ["b", "c"])
        #expect(picks.ids == ["b", "c", "d"])
        picks.toggle(all: ["b", "c"])
        #expect(picks.ids == ["d"])
        picks.clear()
        #expect(picks.isEmpty)
    }

    @Test func words() {
        let library = LibraryModel(
            SampleLibrary(filled: true, render: Renderer.jpeg), addressBook: SampleAddressBook())
        #expect(library.words(for: .names("Kopenhagen")) == "Files called “Kopenhagen”")
        #expect(library.words(for: .photos(["photo:gone"])) == "1 photo from around then")
        #expect([0, 7200, -4500, 97_200].map(CameraClock.words) == ["0 h", "+2 h", "−1 h 15 min", "+1 d 3 h"])
    }
}
