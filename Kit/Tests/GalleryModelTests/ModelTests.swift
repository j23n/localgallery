import Foundation
import GalleryModel
import Testing

@Test func stepsOfDifferentKindsCombine() {
    let crop = EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 0.5), light: .init(exposure: 0.2))
    let mono = EditSteps(mono: .init())
    let both = crop.combined(with: mono)
    #expect(both == EditSteps(crop: crop.crop, light: crop.light, mono: mono.mono))
    #expect(mono.combined(with: crop) == both)
}

@Test func theSameStepWithDifferentValuesDoesNotCombine() {
    let a = EditSteps(light: .init(exposure: 0.2))
    #expect(a.combined(with: EditSteps(light: .init(exposure: 0.3), mono: .init())) == nil)
    #expect(a.combined(with: a) == a)
}

@Test func aCropDoesNotCombineWithSomebodyElsesTurn() {
    let crop = EditSteps(crop: .init(x: 0, y: 0, width: 0.5, height: 0.5))
    #expect(crop.combined(with: EditSteps(angle: .init(turns: 1))) == nil)
}

@Test func stepsEncodeWithSortedKeysAndComeBack() throws {
    let steps = EditSteps(crop: .init(x: 0.25, y: 0, width: 0.5, height: 1), mono: .init())
    let text = try steps.encoded()
    #expect(text == #"{"crop":{"height":1,"width":0.5,"x":0.25,"y":0},"mono":{"strength":1}}"#)
    #expect(try EditSteps(encoded: text) == steps)
}

@Test func fourTurnsComeBackToTheSameCrop() {
    let steps = EditSteps(angle: .init(degrees: 2), crop: .init(x: 0.5, y: 0.125, width: 0.25, height: 0.5))
    #expect(steps.turned.crop == .init(x: 0.375, y: 0.5, width: 0.5, height: 0.25))
    #expect(steps.turned.turned.turned.turned == steps)
}

@Test func stepsThatChangeNothingAreCleanedAway() {
    let steps = EditSteps(
        angle: .init(), crop: .init(x: 0, y: 0, width: 1, height: 1), light: .init(), color: .init(warmth: 0.1),
        mono: .init(strength: 0))
    #expect(steps.cleaned.names == [.color])
}

@Test func aPhotoCountsToTheMonthOfItsOwnPlace() throws {
    // 2026-10-31 23:30 in Tokyo is still October there, whatever this computer's zone.
    let date = try #require(ISO8601DateFormatter().date(from: "2026-10-31T14:30:00Z"))
    let tokyo = Photo(
        id: "photo:1", name: "a", width: 1, height: 1, added: date, taken: CaptureDate(date: date, offset: 32_400))
    let later = Photo(
        id: "photo:2", name: "b", width: 1, height: 1, added: date,
        taken: CaptureDate(date: date.addingTimeInterval(3600), offset: 32_400))
    #expect([later, tokyo].byMonth().map(\.id) == ["2026-11", "2026-10"])
}

@Test func gridsLeaveOutHiddenTrashedAndUnpickedPhotos() {
    let photo = Photo(id: "photo:1", name: "a", width: 1, height: 1, added: .now)
    var hidden = photo
    hidden.isHidden = true
    var trashed = photo
    trashed.trashed = .now
    var frame = photo
    frame.isPick = false
    #expect([hidden, photo, trashed, frame].browsable == [photo])
}

@Test func foldersThatContainEachOtherEndTheSearch() {
    let state = LibraryState(albums: [
        Album(id: "album:a", name: "A", kind: .folder, parent: "album:b"),
        Album(id: "album:b", name: "B", kind: .folder, parent: "album:a"),
    ])
    #expect(state.isAlbum("album:a", inside: "album:b"))
    #expect(!state.isAlbum("album:a", inside: "album:c"))
}

@Test func aSearchFindsNamesCaptionsTagsPeopleAndPlaces() {
    var photo = Photo(
        id: "photo:1", name: "IMG_1.JPG", width: 1, height: 1, added: .now, caption: "Café am See",
        tags: ["Nature/Lake"], people: ["person:1"])
    let names = ["person:1": "Ruth"]
    #expect(photo.matches("cafe ruth", people: names))
    #expect(photo.matches("lake", people: names))
    #expect(!photo.matches("cafe tom", people: names))
    // Tags count from the start of a word.
    #expect(photo.matches("nat", people: names) && !photo.matches("ake", people: names))
    photo.place = Place(latitude: 52.5, longitude: 13.4)
    #expect(photo.matches("ruth berlin", people: names) { $0.latitude > 0 ? "Berlin, Germany" : nil })
}

@Test func countsWhatThereIsAboutFacesAndTags() {
    let area = FaceArea(x: 0, y: 0, width: 1, height: 1)
    var one = Photo(id: "photo:1", name: "1", width: 1, height: 1, originalBytes: 1, added: .distantPast, tags: ["Dog", "Trips"])
    one.foundTags = ["Dog"]
    one.faces = [Face(id: "a", area: area, person: "person:ada"), Face(id: "b", area: area)]
    var two = one.copy(id: "photo:2")
    two.tags = ["Dog"]
    two.faces = []
    var gone = one.copy(id: "photo:3")
    gone.tags = ["Cat"]
    gone.trashed = .distantPast
    let state = LibraryState(photos: [one, two, gone], people: [Person(id: "person:ada", name: "Ada")])
    #expect(state.faceNumbers == FaceNumbers(faces: 2, unnamed: 1, people: 1))
    #expect(state.tagNumbers == TagNumbers(photos: 2, tags: 2, own: 1))
}
