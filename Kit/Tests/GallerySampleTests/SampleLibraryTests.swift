import Foundation
import GalleryModel
import GalleryPlaces
import SyncKitUI
import Testing

@testable import GallerySample

/// Gives back the steps instead of drawing them.
private let render: PictureRenderer = { base, steps, _ in base.prefix(4) + Data(try steps.encoded().utf8) }

private func filled() -> SampleLibrary { SampleLibrary(filled: true, render: render) }

private func state(of library: SampleLibrary) async throws -> LibraryState {
    var states = library.updates().makeAsyncIterator()
    return try #require(await states.next())
}

@Test func everyPhotoHasAPicture() async throws {
    let library = filled()
    let photos = try await state(of: library).photos
    #expect(photos.count == 28)
    for photo in photos {
        #expect(try await !library.picture(of: photo.id, edit: photo.shownEdit, size: .thumb).isEmpty)
    }
}

@Test func theLivePhotoHasAVideo() async throws {
    let library = filled()
    let live = try await state(of: library).photos.filter(\.playsLive)
    #expect(live.map(\.id) == ["photo:snow"])
    let video = try await library.liveVideo(of: "photo:snow")
    #expect(video.pathExtension == "mov")
    #expect(try !Data(contentsOf: video).isEmpty)
    await library.release(video)
    #expect(!FileManager.default.fileExists(atPath: video.path))
    await #expect(throws: LibraryError.notFound) { try await library.liveVideo(of: "photo:lake") }
}

@Test func everythingNamedExists() async throws {
    let state = try await state(of: filled())
    let photos = Set(state.photos.map(\.id))
    let people = Set(state.people.map(\.id))
    #expect(state.albums.allSatisfy { photos.isSuperset(of: $0.photos) })
    #expect(state.photos.allSatisfy { people.isSuperset(of: $0.people) })
    #expect(state.reviews.compactMap(\.photo).allSatisfy(photos.contains))
    #expect(state.reviews.compactMap(\.album).allSatisfy(Set(state.albums.map(\.id)).contains))
}

@Test func anAlbumThatCameBackIsKeptOrDeleted() async throws {
    for (answer, isThere) in [(ReviewAnswer.keepAlbum, true), (.deleteAlbum, false)] {
        let library = filled()
        try await library.perform(.answer(reviewID: "review-walks", answer))
        let after = try await state(of: library)
        #expect(after.albums.contains { $0.id == "album:walks" } == isThere)
        #expect(after.photos.count == 28 && after.reviews.allSatisfy { $0.album == nil })
    }
}

@Test func anAnswerShowsTheChosenEditAndClearsTheQuestion() async throws {
    let library = filled()
    try await library.perform(.answer(reviewID: "review-lake", .useEdit("lake-warm")))
    let after = try await state(of: library)
    #expect(after.photos.first { $0.id == "photo:lake" }?.shownEdit == "lake-warm")
    #expect(!after.reviews.contains { $0.id == "review-lake" })
}

@Test func combiningSavesANewVersionWithBothSteps() async throws {
    let library = filled()
    try await library.perform(.answer(reviewID: "review-lake", .combineEdits))
    let photo = try #require(await state(of: library).photos.first { $0.id == "photo:lake" })
    #expect(photo.edits.count == 3)
    #expect(photo.shown?.steps?.names == [.crop, .light, .color, .mono])
}

@Test func keepingBothMakesASecondPhotoWithTheOtherEdit() async throws {
    let library = filled()
    try await library.perform(.answer(reviewID: "review-lake", .keepBothEdits))
    let after = try await state(of: library)
    #expect(after.photos.count == 29)
    #expect(
        after.photos.filter { $0.name == "IMG_4814.JPG" }.compactMap(\.shownEdit).sorted() == [
            "lake-mono", "lake-warm",
        ])
    #expect(after.albums.first { $0.id == "album:eibsee" }?.photos.count == 6)
}

@Test func mergingPeopleMovesTheirPhotos() async throws {
    let library = filled()
    try await library.perform(.answer(reviewID: "review-jonas", .mergePeople))
    let after = try await state(of: library)
    #expect(!after.people.contains { $0.id == "person:jonas-2" })
    #expect(after.photos.filter { $0.people.contains("person:jonas") }.count == 2)
}

@Test func namingAFacePutsItsPersonOnThePhoto() async throws {
    let library = filled(), ada = "person:ada"
    try await library.perform(.nameFace("photo:p1", face: "face", .known(ada)))
    #expect(try await state(of: library).photos.first { $0.id == "photo:p1" }?.people == [ada])
    try await library.perform(.removePerson(["photo:p1"], ada))
    let photo = try #require(await state(of: library).photos.first { $0.id == "photo:p1" })
    #expect(photo.people.isEmpty && photo.faces.map(\.person) == [nil])
    #expect(try await state(of: library).people.first { $0.id == ada }?.cover == "photo:p5")
    try await library.perform(.removePerson(["photo:p5"], ada, instead: .known("person:lena")))
    #expect(try await state(of: library).photos.first { $0.id == "photo:p5" }?.people.contains("person:lena") == true)
    #expect(try await state(of: library).people.first { $0.id == ada }?.cover == nil)
    try await library.perform(.addFace("photo:lake", id: "new", FaceArea(x: 0, y: 0, width: 0.1, height: 0.1), .new(id: "person:new", name: "Nia")))
    let after = try await state(of: library)
    #expect(after.people.contains { $0.name == "Nia" })
    #expect(after.photos.first { $0.id == "photo:lake" }?.people == ["person:new"])
}

@Test func deletedPhotosStayUntilErased() async throws {
    let library = filled()
    try await library.perform(.trash(["photo:lake"]))
    #expect(try await state(of: library).photos.first { $0.id == "photo:lake" }?.trashed != nil)
    try await library.perform(.erase(["photo:lake"]))
    let after = try await state(of: library)
    #expect(!after.photos.contains { $0.id == "photo:lake" })
    #expect(!after.reviews.contains { $0.id == "review-lake" })
}

@Test func aFolderCannotGoIntoItself() async throws {
    let library = filled()
    await #expect(throws: LibraryError.self) {
        try await library.perform(.moveAlbum("album:trips", to: AlbumSpot(parent: "album:trips")))
    }
}

@Test func removingAFolderKeepsItsAlbums() async throws {
    let library = filled()
    try await library.perform(.removeFolder("album:trips"))
    #expect(
        try await state(of: library).albums(in: nil).map(\.id) == [
            "album:eibsee", "album:coast", "album:family", "album:walks",
        ])
    try await library.perform(.moveAlbum("album:walks", to: AlbumSpot(parent: "album:family", before: "album:slides")))
    #expect(try await state(of: library).albums(in: "album:family").map(\.id) == ["album:walks", "album:slides"])
}

@Test func theSampleHasSyncToLookAt() async throws {
    let sync = try await SampleSync(filled(), isOn: true, hasNews: true)
    #expect(await sync.phase == .on)
    let contents = await sync.contents()
    #expect(contents?.text == "28 photos and 4 albums")
    #expect(try await sync.sync().recoveryCodeChanged)
    try await sync.acknowledgeCodeChange()
    #expect(try await !sync.sync().recoveryCodeChanged)
    #expect(await sync.devices().map(\.id).suffix(2) == ["other", "pad"])
    _ = try await sync.remove("pad")
    #expect(await sync.devices().count == 2)
}

@Test func foundTagsShowOnlyWhileFindingIsOn() async throws {
    let library = filled()
    func lake() async throws -> Photo { try #require(await state(of: library).photos.first { $0.id == "photo:lake" }) }
    #expect(try await lake().tags == ["Nature/Lake", "Nature/Mountain", "Places/Pier"])
    try await library.perform(.addTag(["photo:lake"], "Places/Pier"))
    try await library.perform(.setFindsTags(false))
    #expect(try await lake().tags == ["Nature/Lake", "Places/Pier"])
    try await library.perform(.setFindsTags(true))
    #expect(try await lake().foundTags == ["Nature/Mountain"])
}

@Test func anImportedAlbumComesWithItsFolder() async throws {
    let library = SampleLibrary(filled: false, render: render)
    let outside = SampleOutsideLibrary()
    let contents = try await outside.contents { _, _ in }
    let album = try #require(contents.albums.first { $0.kind == .album && $0.parent != nil })
    for try await _ in library.importPhotos(contents, from: outside, album: album.id) {}
    let state = try await state(of: library)
    let folder = try #require(state.albums.first { $0.kind == .folder })
    #expect(state.albums.count == 2 && state.albums.contains { $0.name == album.name && $0.parent == folder.id })
    #expect(state.photos.count == album.photos.count)
    #expect(state.sync.libraryBytes == state.photos.reduce(0) { $0 + $1.originalBytes })
}

@Test func similarPhotosAreSettled() async throws {
    let library = SampleLibrary(filled: true, similar: 4, render: render)
    let groups = try await state(of: library).similar
    #expect(groups.map(\.photos.count) == [6, 24, 12, 9])
    let photos = groups[0].photos
    #expect(try await library.picture(of: photos[0], edit: nil, size: .thumb) != library.picture(of: photos[1], edit: nil, size: .thumb))
    try await library.perform(.chooseSimilar(keep: [photos[2]], trash: photos.filter { $0 != photos[2] }))
    let after = try await state(of: library)
    #expect(after.similar == Array(groups[1...]))
    #expect(after.photos.count { $0.trashed != nil } == 5)
}

@Test func aLargeLibraryIsWhole() {
    let state = SampleContent.large(photos: 2000, albums: 20, largest: 600).state
    let photos = Set(state.photos.map(\.id))
    #expect(photos.count == 2028 && state.photos.count == 2028)
    #expect(state.albums.allSatisfy { photos.isSuperset(of: $0.photos) && Set($0.photos).count == $0.photos.count })
    #expect(state.albums.map(\.photos.count).max() == 600)
    #expect(Set(state.photos.compactMap(\.place)).count > 30)
}

@Test func aSampleCanHaveManyGroups() async throws {
    let library = SampleLibrary(filled: true, similar: 500, render: render)
    let state = try await state(of: library)
    #expect(state.similar.count == 500)
    #expect(Set(state.similar.map(\.id)).count == 500)
    #expect(Set(state.photos.map(\.id)).count == state.photos.count)
}

@Test func aResetKeepsWhatThePersonDidOrForgetsItToo() async throws {
    let library = filled(), before = try await state(of: library)
    try await library.perform(.resetTags(.found))
    try await library.perform(.resetFaces(.found))
    let kept = try await state(of: library)
    #expect(kept.people == before.people && kept.photos.allSatisfy(\.foundTags.isEmpty))
    #expect(kept.photos.map { Set($0.tags) } == before.photos.map { Set($0.tags).subtracting($0.foundTags) })
    #expect(kept.tagging.look.isRunning && kept.faceFinding.look.isRunning)

    try await library.perform(.resetTags(.everything))
    try await library.perform(.resetFaces(.everything))
    let empty = try await state(of: library)
    #expect(empty.people.isEmpty && empty.photos.allSatisfy { $0.tags.isEmpty && $0.people.isEmpty && $0.faces.isEmpty })
}

@Test func missingPlacesAreOfEachKind() async throws {
    let library = SampleLibrary(filled: true, missesPlaces: true, render: render)
    var updates = library.updates().makeAsyncIterator()
    let state = try #require(await updates.next())
    let found = MissingPlaces(state.photos, albums: state.albums)
    #expect(found.certain.filter { $0.hasPrefix("photo:lakeside") }.count == 12)
    #expect(found.suggested.prefix(5).map(\.count) == [86, 34, 16, 13, 9])
    #expect(found.unknown.contains { $0.count == 41 })
    let places = found.suggested.reduce(into: [:]) { $0.merge(found.places(of: $1)) { first, _ in first } }
    try await library.perform(.setPlaces(places))
    let placed = try #require(await updates.next()), sorted = MissingPlaces(placed.photos, albums: placed.albums)
    #expect(sorted.placed.reduce(0) { $0 + $1.count } == places.count && sorted.suggested.isEmpty)
    // Taken back, everything is suggested again.
    try await library.perform(.forgetPlaces(Array(places.keys)))
    let back = try #require(await updates.next())
    #expect(MissingPlaces(back.photos, albums: back.albums) == found)
    // One that the person takes away stays unknown.
    try await library.perform(.setPlace(["photo:lakeside-0"], nil))
    let taken = try #require(await updates.next())
    let after = MissingPlaces(taken.photos, albums: taken.albums)
    #expect(!after.certain.contains("photo:lakeside-0") && after.unknown.contains { $0.photos == ["photo:lakeside-0"] })
}
