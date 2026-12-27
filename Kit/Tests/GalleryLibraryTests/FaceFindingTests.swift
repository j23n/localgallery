import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Finds a face for each word such as `ada:3`, side by side: photo 3 of Ada.
final class TextFinder: FaceFinder, @unchecked Sendable {
    private let lock = NSLock()
    private var looks = 0
    var count: Int { lock.withLock { looks } }

    func faces(in picture: Data) async throws -> [FoundFace] {
        lock.withLock { looks += 1 }
        let words = String(decoding: picture, as: UTF8.self).split(separator: " ").filter { $0.contains(":") }
        return words.enumerated().map { index, word in
            let parts = word.split(separator: ":")
            return FoundFace(area: FaceArea(x: 0.1 + 0.3 * Double(index), y: 0.2, width: 0.2, height: 0.3), print: Self.print(String(parts[0]), Int(parts[1]) ?? 0))
        }
    }

    /// Two of one person are about 0.8 alike, two of different people about 0.
    static func print(_ name: String, _ number: Int) -> [Float] {
        func numbers(_ text: String) -> [Float] {
            var state = text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            return (0..<128).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Float(state >> 33) / Float(1 << 31) - 0.5
            }
        }
        let own = zip(numbers(name), numbers("\(name) \(number)")).map { $0 + 0.5 * $1 }
        let length = own.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return own.map { $0 / length }
    }
}

/// Finds nothing until it's released.
final class HeldFinder: FaceFinder {
    private let held = AsyncStream<Void>.makeStream()
    func release() { held.continuation.finish() }

    func faces(in picture: Data) async throws -> [FoundFace] {
        for await _ in held.stream {}
        return []
    }
}

/// Finds nothing, and waits before one of its pictures.
final class PausingFinder: FaceFinder, @unchecked Sendable {
    private let pause: Int, time: Duration
    private let lock = NSLock()
    private var looks = 0
    private let reached = AsyncStream<Void>.makeStream(), held = AsyncStream<Void>.makeStream()

    /// - Parameter time: how long each look takes.
    init(before pause: Int, time: Duration = .zero) {
        self.pause = pause
        self.time = time
    }

    func waitForPause() async { for await _ in reached.stream {} }
    func goOn() { held.continuation.finish() }

    func faces(in picture: Data) async throws -> [FoundFace] {
        let look = lock.withLock {
            looks += 1
            return looks
        }
        if look == pause {
            reached.continuation.finish()
            for await _ in held.stream {}
        }
        if time > .zero { try await Task.sleep(for: time) }
        return []
    }
}

@Suite struct FaceFindingTests {
    private let world: World
    init() throws { world = try World() }

    private func device(_ name: String, _ kind: Device.Kind, _ finder: TextFinder) -> LibraryConfiguration {
        var configuration = world.configuration(name, kind)
        configuration.faceFinder = finder
        return configuration
    }

    private func first(_ finder: TextFinder = TextFinder()) async throws -> SyncedLibrary {
        try await world.start(device("Mac", .mac, finder))
    }

    private func add(_ library: SyncedLibrary, _ texts: String...) async throws {
        for text in texts { #expect(try await library.add(world.file(text.replacing(" ", with: "-") + ".jpg", "photo " + text)).added.count == 1) }
        await rest(library)
    }

    /// Waits until the library has looked at everything and sorted it.
    private func rest(_ library: SyncedLibrary) async {
        await library.startLooking()
        await library.looking.finish()
        await library.startSorting()
        await library.sorting.finish()
    }

    private func names(_ library: SyncedLibrary) async -> [String: [String]] {
        let state = await library.state(), names = Dictionary(uniqueKeysWithValues: state.people.map { ($0.id, $0.name) })
        return Dictionary(uniqueKeysWithValues: state.photos.map { ($0.name, $0.people.compactMap { names[$0] }.sorted()) })
    }

    @Test func nothingHappensBeforeThePersonSaysYes() async throws {
        let finder = TextFinder(), mac = try await first(finder)
        try await add(mac, "ada:1")
        #expect(finder.count == 0)
        #expect(await mac.state().faceFinding == FaceFinding(isOn: nil, isPossible: true))
        try await mac.perform(.setFindsFaces(true))
        await rest(mac)
        #expect(finder.count == 1)
        #expect(await mac.state().photos.first?.faces.count == 1)
        #expect(await mac.state().faceFinding == FaceFinding(isOn: true, isPossible: true, look: LookState(done: 1)))
    }

    @Test func aGroupGetsANameAndNewPhotosFollow() async throws {
        let mac = try await first(), phoneFinder = TextFinder()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2 tom:1", "ada:3", "tom:2")
        let group = try #require(await mac.state().faceGroups.first)
        #expect(await mac.state().faceGroups.count == 1 && group.faces.count == 3 && group.likely == nil)
        let ada = Person.newID()
        try await mac.perform(.nameFaces(group.faces, .new(id: ada, name: "Ada")))
        #expect(await mac.state().faceGroups.isEmpty)
        await rest(mac)
        try await add(mac, "ada:4")
        #expect(await names(mac) == ["ada:1.jpg": ["Ada"], "ada:2-tom:1.jpg": ["Ada"], "ada:3.jpg": ["Ada"], "tom:2.jpg": [], "ada:4.jpg": ["Ada"]])
        let new = try #require(await mac.state().photos.first { $0.name == "ada:4.jpg" })
        #expect(new.faces.map(\.isGuess) == [true])

        // Another device comes to the same without looking at a photo.
        let phone = try await world.join(device("Phone", .phone, phoneFinder), to: mac)
        try await world.settle(mac, phone)
        await rest(phone)
        #expect(phoneFinder.count == 0)
        #expect(await names(phone) == names(mac))

        // A no counts at once and stays, on both.
        try await phone.perform(.unnameFace(new.id, face: new.faces[0].id))
        #expect(await names(phone)["ada:4.jpg"] == [])
        await rest(phone)
        try await world.settle(phone, mac)
        await rest(mac)
        #expect(await names(phone)["ada:4.jpg"] == [])
        #expect(await names(mac)["ada:4.jpg"] == [])
        #expect(await mac.state().reviews.isEmpty)
    }

    @Test func aSingleFaceBelongsToTheOnlyName() async throws {
        let mac = try await first(), ada = Person.newID()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2")
        let id = try #require(await mac.state().photos.first { $0.name == "ada:1.jpg" }?.id)
        try await mac.perform(.addPerson([id], .new(id: ada, name: "Ada")))
        await rest(mac)
        #expect(await names(mac) == ["ada:1.jpg": ["Ada"], "ada:2.jpg": ["Ada"]])
        // Taken off, the photo doesn't get the name again.
        try await mac.perform(.removePerson([id], ada))
        await rest(mac)
        #expect(await names(mac)["ada:1.jpg"] == [])
    }

    @Test func turnedOffItForgetsWhatFacesLookLike() async throws {
        let mac = try await first()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2", "ada:3", "tom:1")
        let faces = try #require(await mac.state().faceGroups.first?.faces)
        try await mac.perform(.nameFaces(Array(faces.prefix(2)), .new(id: Person.newID(), name: "Ada")))
        await rest(mac)
        let phone = try await world.join(device("Phone", .phone, TextFinder()), to: mac)
        try await world.settle(mac, phone)
        #expect(await phone.look { $0.index.allPrints().count } == 4)
        try await mac.perform(.setFindsFaces(false))
        await rest(mac)
        try await world.settle(mac, phone)
        await rest(phone)
        for library in [mac, phone] {
            #expect(await library.look { $0.index.allPrints().isEmpty })
            #expect(try await library.engine.entities(kind: Layout.prints).isEmpty)
            let state = await library.state()
            #expect(state.faceGroups.isEmpty && state.faceFinding.isOn == false)
            // Only the names that the person gave are left.
            #expect(state.photos.flatMap(\.faces).count == 2 && state.photos.flatMap(\.people).count == 2)
        }
        // On again, it looks at everything anew, and the names are still there.
        try await phone.perform(.setFindsFaces(true))
        await rest(phone)
        #expect(await phone.state().photos.flatMap(\.faces).count == 4)
        #expect(await names(phone).values.filter { $0 == ["Ada"] }.count == 3)
    }

    @Test func aResetFindsFacesAnewAndKeepsTheNames() async throws {
        let mac = try await first(), phone = try await world.join(device("Phone", .phone, TextFinder()), to: mac), ada = Person.newID()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2", "ada:3", "tom:1")
        let faces = try #require(await mac.state().faceGroups.first?.faces)
        try await mac.perform(.nameFaces(Array(faces.prefix(2)), .new(id: ada, name: "Ada")))
        await rest(mac)
        let token = await mac.look { $0.library.faceRound }
        // Nothing looks until it's settled what shows right after.
        await mac.looking.stop()
        try await mac.perform(.resetFaces(.found))
        await mac.sorting.finish()
        #expect(await mac.look { $0.library.faceRound } != token)
        #expect(await mac.look { $0.index.allPrints().isEmpty })
        #expect(await mac.state().photos.flatMap(\.faces).count == 2)
        #expect(await mac.state().faceGroups.isEmpty)
        #expect(await mac.state().faceFinding.look.ready == 4)

        try await world.settle(mac, phone)
        await rest(phone)
        #expect(await phone.state().photos.flatMap(\.faces).count == 4)
        #expect(await names(phone).values.filter { $0 == ["Ada"] }.count == 3)
        #expect(await phone.state().people.map(\.id) == [ada])
        #expect(await phone.state().faceFinding.look == LookState(done: 4))
    }

    /// Whatever the person said about faces and people is the same afterwards.
    @Test func aResetKeepsEverythingThatThePersonSaid() async throws {
        let mac = try await first(), phone = try await world.join(device("Phone", .phone, TextFinder()), to: mac), ada = Person.newID(), eva = Person.newID()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2", "ada:3", "tom:1", "lena:1")
        try await mac.perform(.nameFaces(#require(await mac.state().faceGroups.first?.faces), .new(id: ada, name: "Ada")))
        await rest(mac)
        try await add(mac, "ada:4")
        func photo(_ name: String) async throws -> Photo { try #require(await mac.state().photos.first { $0.name == name }) }
        let one = try await photo("ada:1.jpg"), four = try await photo("ada:4.jpg"), tom = try await photo("tom:1.jpg"), lena = try await photo("lena:1.jpg")
        #expect(four.faces.map(\.person) == [ada] && four.faces[0].isGuess)
        try await mac.perform(.unnameFace(four.id, face: four.faces[0].id))
        try await mac.perform(.removeFace(lena.id, face: lena.faces[0].id))
        let area = FaceArea(x: 0.6, y: 0.6, width: 0.2, height: 0.2)
        try await mac.perform(.addFace(lena.id, id: Face.newID(), area, .new(id: eva, name: "Eva")))
        try await mac.perform(.addPerson([tom.id], .known(eva)))
        try await mac.perform(.renamePerson(ada, "Ada Berg"))
        try await mac.perform(.setPersonCover(ada, one.id))
        try await mac.perform(.setPersonFeatured(ada, true))
        await rest(mac)
        try await world.settle(mac, phone)
        await rest(phone)
        let people = await mac.state().people, said = await names(mac)
        #expect(said == [
            "ada:1.jpg": ["Ada Berg"], "ada:2.jpg": ["Ada Berg"], "ada:3.jpg": ["Ada Berg"], "ada:4.jpg": [], "tom:1.jpg": ["Eva"], "lena:1.jpg": ["Eva"],
        ])

        try await phone.perform(.resetFaces(.found))
        // The names don't go away while it looks again.
        #expect(await names(phone) == said)
        await rest(phone)
        try await world.settle(phone, mac)
        await rest(mac)
        for library in [mac, phone] {
            #expect(await library.state().faceFinding.look == LookState(done: 6))
            #expect(await library.state().people == people)
            #expect(await names(library) == said)
            // The one that the person marked is there, and the one they removed isn't.
            let faces = try #require(await library.state().photos.first { $0.id == lena.id }).faces
            #expect(faces.map(\.person) == [eva] && faces.map(\.area) == [area])
        }
    }

    @Test func aFullResetForgetsThePeopleToo() async throws {
        let mac = try await first(), phone = try await world.join(device("Phone", .phone, TextFinder()), to: mac)
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2", "ada:3", "tom:1", "lena:1")
        try await mac.perform(.nameFaces(#require(await mac.state().faceGroups.first?.faces), .new(id: Person.newID(), name: "Ada")))
        func photo(_ name: String) async throws -> Photo { try #require(await mac.state().photos.first { $0.name == name }) }
        // Someone without a face, a face that nobody has to know, and one that the person marked.
        let tom = try await photo("tom:1.jpg"), lena = try await photo("lena:1.jpg"), area = FaceArea(x: 0.6, y: 0.6, width: 0.2, height: 0.2)
        try await mac.perform(.addPerson([tom.id], .new(id: Person.newID(), name: "Eva")))
        try await mac.perform(.removeFace(lena.id, face: lena.faces[0].id))
        try await mac.perform(.addFace(lena.id, id: Face.newID(), area, .new(id: Person.newID(), name: "Ada")))
        await rest(mac)
        try await world.settle(mac, phone)
        #expect(await phone.state().people.count == 3)

        try await phone.perform(.resetFaces(.everything))
        let empty = await phone.state()
        #expect(empty.people.isEmpty && empty.reviews.isEmpty)
        await rest(phone)
        try await world.settle(phone, mac)
        await rest(mac)
        for library in [mac, phone] {
            let state = await library.state()
            #expect(state.people.isEmpty && state.reviews.isEmpty && state.photos.allSatisfy(\.people.isEmpty))
            #expect(state.photos.map(\.faces.count) == [1, 1, 1, 1, 1])
            #expect(state.faceGroups.map(\.faces.count) == [3])
        }
    }

    @Test func aResetLeavesFindingFacesOff() async throws {
        let finder = TextFinder(), mac = try await first(finder)
        try await add(mac, "ada:1")
        let id = try #require(await mac.state().photos.first?.id)
        try await mac.perform(.addPerson([id], .new(id: Person.newID(), name: "Ada")))
        try await mac.perform(.resetFaces(.found))
        #expect(await mac.state().people.count == 1)
        #expect(await mac.state().faceFinding.isOn == nil)
        try await mac.perform(.setFindsFaces(false))
        try await mac.perform(.resetFaces(.everything))
        await rest(mac)
        let state = await mac.state()
        #expect(state.people.isEmpty && state.photos.allSatisfy(\.people.isEmpty))
        #expect(state.faceFinding.isOn == false && finder.count == 0)
    }

    @Test func anOlderAppLeavesWhatANewerOneSaw() async throws {
        let finder = TextFinder(), mac = try await first(finder)
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1")
        let id = try #require(await mac.state().photos.first?.id), looks = finder.count
        let token = try #require(await mac.look { $0.library.faceRound }), print = TextFinder.print("ada", 1)
        // As a newer app on another device writes it.
        let photo = try #require(DocumentID(id)), prints = try #require(DocumentID.random(kind: Layout.prints))
        let newer = "\(FacePrints.version + 1)/\(token)"
        let steps: [SyncedLibrary.Step] = [
            (photo, { @Sendable in try $0.put(FacePrints.field, newer) }),
            (prints, { @Sendable in try FacePrints.write(["one": print], of: id, round: newer, to: $0) }),
        ]
        try await mac.engine.edit(steps)
        try await mac.refresh([photo, prints])
        try await mac.dropOldPrints()
        await rest(mac)
        #expect(finder.count == looks)
        #expect(await mac.look { $0.index.prints(prints.description)?.round } == newer)
        #expect(FacePrints.covers("2/a", "1/a") && !FacePrints.covers("1/a", "2/a") && !FacePrints.covers("2/b", "1/a"))
    }

    @Test func anErasedPhotoTakesItsFacesAlong() async throws {
        let mac = try await first()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "tom:1")
        let id = try #require(await mac.state().photos.first { $0.name == "ada:1.jpg" }?.id)
        try await mac.perform(.trash([id]))
        try await mac.perform(.erase([id]))
        #expect(await mac.look { $0.index.allPrints().count } == 1)
        #expect(try await mac.engine.entities(kind: Layout.prints).count == 1)
    }

    @Test func twoDevicesLookAtOnePhotoAtOnce() async throws {
        let mac = try await world.first()
        for number in 1...3 { _ = try await mac.add(world.file("\(number).jpg", "photo ada:\(number)")) }
        try await mac.perform(.setFindsFaces(true))
        let phone = try await world.join(device("Phone", .phone, TextFinder()), to: mac)
        let pad = try await world.join(device("iPad", .pad, TextFinder()), to: mac)
        try await world.atOnce {
            try await world.settle(phone)
            await rest(phone)
            try await phone.sync()
        } _: {
            try await world.settle(pad)
            await rest(pad)
            try await pad.sync()
        }
        try await world.settle(phone, pad, mac)
        for library in [phone, pad, mac] {
            await rest(library)
            let state = await library.state()
            #expect(state.photos.map(\.faces.count) == [1, 1, 1])
            #expect(state.faceGroups.map(\.faces.count) == [3])
        }
        #expect(await phone.state().faceGroups == pad.state().faceGroups)
        // One name reaches both marks of the face.
        let faces = try #require(await mac.state().faceGroups.first?.faces)
        try await mac.perform(.nameFaces(faces, .new(id: Person.newID(), name: "Ada")))
        try await world.settle(mac, phone, pad)
        #expect(await names(pad).values.allSatisfy { $0 == ["Ada"] })
    }

    @Test func facesNobodyKnowsStayAway() async throws {
        let mac = try await first()
        try await mac.perform(.setFindsFaces(true))
        try await add(mac, "ada:1", "ada:2", "ada:3")
        try await mac.perform(.removeFaces(#require(await mac.state().faceGroups.first?.faces)))
        await rest(mac)
        #expect(await mac.state().faceGroups.isEmpty)
        #expect(await mac.state().photos.allSatisfy(\.faces.isEmpty))
        // Also after another look.
        try await mac.perform(.setFindsFaces(false))
        try await mac.perform(.setFindsFaces(true))
        await rest(mac)
        #expect(await mac.state().photos.allSatisfy(\.faces.isEmpty))
    }

    /// A slow look is written down before there are 20. By itself, it takes longer
    /// than the library waits, so a busy machine doesn't change what's written.
    @Test func movesOnWhenALookTakesLong() async throws {
        let finder = PausingFinder(before: 2, time: .milliseconds(2100))
        var configuration = world.configuration("Mac")
        configuration.faceFinder = finder
        let mac = try await world.start(configuration)
        for name in 1...2 { _ = try await mac.add(world.file("\(name).jpg", "photo \(name)")) }
        try await mac.perform(.setFindsFaces(true))
        await finder.waitForPause()
        #expect(await mac.looks().faces.progress == LookProgress(done: 1, total: 2))
        finder.goOn()
        await mac.looking.finish()
        #expect(await mac.looks().faces == LookState(done: 2))
    }

    @Test func saysHowFarItIsWhileItLooks() async throws {
        let finder = PausingFinder(before: 23)
        var configuration = world.configuration("Mac")
        configuration.faceFinder = finder
        let mac = try await world.start(configuration)
        for name in 1...25 { _ = try await mac.add(world.file("\(name).jpg", "photo \(name)")) }
        #expect(await mac.state().faceFinding.look.progress == nil)

        try await mac.perform(.setFindsFaces(true))
        await finder.waitForPause()
        await mac.publish()
        // It writes down 20 at a time.
        #expect(await mac.state().faceFinding.look.progress == LookProgress(done: 20, total: 25))
        #expect(await mac.state().tagging.look.progress == nil)

        finder.goOn()
        await mac.looking.finish()
        #expect(await mac.state().faceFinding == FaceFinding(isOn: true, isPossible: true, look: LookState(done: 25)))
    }
}

@Suite struct FaceSorterTests {
    private func face(_ photo: String, _ who: String, _ number: Int, name: String? = nil, refused: Set<String> = []) -> FaceSorter.Input {
        FaceSorter.Input(ref: FaceRef(photo: photo, face: who), print: TextFinder.print(who, number), date: Date(timeIntervalSince1970: Double(number)), name: name, refused: refused)
    }

    @Test func nobodyIsOnAPhotoTwice() {
        // Twins, or one person in a mirror.
        var twin = face("photo:2", "ada", 3)
        twin.ref.face = "twin"
        let faces = [face("photo:1", "ada", 1, name: "person:ada"), face("photo:2", "ada", 2), twin]
        #expect(FaceSorter().sort(faces).guesses.values.sorted() == ["person:ada"])
        #expect(FaceSorter().sort(faces + [face("photo:2", "lena", 1, name: "person:ada")]).guesses.isEmpty)
    }

    @Test func aFewFacesTakeMoreLikeness() {
        /// A face that's as much like the others as it says.
        func one(_ photo: String, _ likeness: Float, name: String? = nil) -> FaceSorter.Input {
            FaceSorter.Input(ref: FaceRef(photo: photo, face: "face"), print: [likeness, (1 - likeness * likeness).squareRoot()],
                             date: Date(timeIntervalSince1970: 0), name: name)
        }
        let named = (1...3).map { one("photo:named \($0)", 1, name: "person:ada") }, other = one("photo:other", 0.61)
        #expect(FaceSorter().sort(named.prefix(1) + [other]).guesses.isEmpty)
        #expect(FaceSorter().sort(named.prefix(1) + [one("photo:other", 0.66)]).guesses.count == 1)
        #expect(FaceSorter().sort(named.prefix(2) + [other]).guesses.count == 1)
        #expect(FaceSorter().sort(named + [one("photo:other", 0.56)]).guesses.count == 1)
    }

    @Test func theSameFacesGiveTheSameGroups() {
        let faces = (0..<60).map { face("photo:\($0)", ["ada", "tom", "lena"][$0 % 3], $0) }
        let sorter = FaceSorter(), whole = FaceSorter().sort(faces)
        #expect(whole.groups.map(\.faces.count) == [20, 20, 20])
        // One by one, in another order.
        for count in stride(from: 5, through: 60, by: 5) { _ = sorter.sort(Array(faces.reversed().prefix(count))) }
        #expect(Set(sorter.sort(faces).groups.map { Set($0.faces) }) == Set(whole.groups.map { Set($0.faces) }))
        // A no keeps the app from asking again whether it's them.
        let named = faces.map { face in
            var face = face
            if face.ref.face == "ada", face.date.timeIntervalSince1970 < 6 { face.name = "person:ada" } else if face.ref.face == "ada" { face.refused = ["person:ada"] }
            return face
        }
        let again = sorter.sort(named)
        #expect(again.guesses.isEmpty && again.groups.map(\.likely) == [nil, nil, nil])
    }

    @Test func oneByteForEachNumberIsEnough() {
        let print = TextFinder.print("ada", 1), again = FacePrints.numbers(FacePrints.data(print))
        #expect(FacePrints.data(print).count == 128)
        #expect(FaceSorter.likeness(print, again) > 0.999)
    }

    @Test func manyPeopleStayApart() {
        // 40 people with 20 photos each.
        let faces = (0..<800).map { face("photo:\($0)", "person \($0 % 40)", $0) }
        let groups = FaceSorter().sort(faces).groups
        #expect(groups.map(\.faces.count) == Array(repeating: 20, count: 40))
        #expect(groups.allSatisfy { Set($0.faces.map(\.face)).count == 1 })
    }
}
