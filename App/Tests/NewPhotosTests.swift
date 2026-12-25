import Foundation
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

/// Apple Photos as a test wants it. The files are drawn photos.
private final class MadeUpPhotos: WatchedOutsideLibrary, @unchecked Sendable {
    private let lock = NSLock()
    private var values = Values()

    struct Values {
        var access = OutsideAccess.all
        var photos: [OutsidePhoto] = []
        /// What's new since the last look.
        var news: Set<String> = []
        var marks: [Data?] = []
        var starts: [Date] = []
        var broken: Set<String> = []
        var copied: [String] = []
        var deleted: Set<String> = []
        var saysYes = true
        var wait = Duration.zero
    }

    func with<Result>(_ body: (inout Values) -> Result) -> Result { lock.withLock { body(&values) } }

    func take(_ ids: String...) {
        with { values in
            for id in ids {
                values.photos.append(
                    OutsidePhoto(id: id, name: "\(id).jpg", files: [OutsideFile(.original, name: "\(id).jpg")]))
                values.news.insert(id)
            }
        }
    }

    var access: OutsideAccess { with { $0.access } }
    func askForAccess() async -> OutsideAccess { access }
    func contents(report: @escaping @Sendable (Int, Int) -> Void) async throws -> OutsideContents {
        with { OutsideContents(photos: $0.photos) }
    }

    func news(since start: Date, after mark: Data?) async throws -> OutsideNews {
        with { values in
            values.marks.append(mark)
            values.starts.append(start)
            // A look without a mark isn't the last one.
            guard mark != nil else { return OutsideNews(photos: Set(values.photos.map(\.id)), mark: Data([1])) }
            defer { values.news = [] }
            return OutsideNews(photos: values.news, mark: Data([UInt8(values.marks.count)]))
        }
    }

    func photos(_ ids: Set<String>) async throws -> [OutsidePhoto] { with { $0.photos.filter { ids.contains($0.id) } } }

    func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {
        try await Task.sleep(for: with { $0.wait })
        let isBroken = with { values in
            values.copied.append(photo.id)
            return values.broken.contains(photo.id)
        }
        if isBroken { throw LibraryError.notReachable }
        try Data("photo \(photo.id)".utf8).write(to: url)
    }

    func delete(_ ids: Set<String>) async throws -> Bool {
        with { values in
            guard values.saysYes else { return false }
            values.deleted.formUnion(ids)
            values.photos.removeAll { ids.contains($0.id) }
            return true
        }
    }
}

@MainActor struct NewPhotosTests {
    private let photos = MadeUpPhotos()
    private let library = SampleLibrary(filled: false, render: { data, _, _ in data })
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "new-photos-" + UUID().uuidString))
    }

    private func model(_ canAdd: @escaping @MainActor () -> Bool = { true }) -> NewPhotos {
        NewPhotos(
            from: photos, into: library, defaults: defaults, now: { Date(timeIntervalSince1970: 1000) }, canAdd: canAdd)
    }

    private var count: Int {
        get async throws {
            var states = library.updates().makeAsyncIterator()
            return try #require(await states.next()).photos.count
        }
    }

    @Test func doesNothingUntilThePersonWantsIt() async throws {
        photos.take("a")
        let model = model()
        await model.copy()
        #expect(model.isUndecided && !model.isOn)
        #expect(photos.with { $0.marks.isEmpty && $0.copied.isEmpty })
        model.turnOff()
        #expect(!model.isUndecided && !self.model().isUndecided)
    }

    @Test func copiesOnlyWhatIsNew() async throws {
        let model = model()
        await model.turnOn()
        #expect(model.start == Date(timeIntervalSince1970: 1000))
        photos.take("a", "b")
        await model.copy()
        await model.copy()
        #expect(try await count == 2 && photos.with { $0.copied.sorted() } == ["a", "b"])
        // The next start goes on from the last look.
        photos.take("c")
        let next = self.model()
        #expect(next.isOn)
        await next.copy()
        #expect(try await count == 3 && photos.with { $0.copied.count } == 3)
        #expect(photos.with { $0.marks.first == .some(nil) && $0.marks.dropFirst().allSatisfy { $0 != nil } })
        #expect(next.progress == nil && next.failure == nil)
    }

    @Test func whatIsStoppedGoesOnLater() async throws {
        let model = model()
        await model.turnOn()
        photos.with { $0.wait = .milliseconds(200) }
        photos.take("a", "b", "c", "d")
        let copy = Task { await model.copy() }
        for _ in 0..<100 where model.progress?.done != 1 { try await Task.sleep(for: .milliseconds(20)) }
        copy.cancel()
        await copy.value
        #expect(try await count < 4)
        photos.with { $0.wait = .zero }
        await self.model().copy()
        #expect(try await count == 4)
    }

    @Test func twoAtOnceCopyEachPhotoOnce() async throws {
        let model = model()
        await model.turnOn()
        photos.take("a", "b", "c")
        async let one: Void = model.copy()
        async let two: Void = model.copy()
        _ = await (one, two)
        #expect(photos.with { $0.copied.count } == 3)
    }

    @Test func waitsForAccessAndForTheLibrary() async throws {
        photos.with { $0.access = .limited }
        photos.take("a")
        let model = model()
        await model.turnOn()
        #expect(model.isOn && model.access == .limited && photos.with { $0.marks.isEmpty })
        photos.with { $0.access = .all }
        await self.model { false }.copy()
        #expect(photos.with { $0.marks.isEmpty })
        await model.copy()
        #expect(try await count == 1)
    }

    @Test func anEarlierDayLooksAtEverythingAgain() async throws {
        let model = model()
        await model.turnOn()
        photos.take("a")
        await model.copy()
        await model.setStart(Date(timeIntervalSince1970: 10))
        #expect(photos.with { $0.marks.last == .some(nil) && $0.starts.last == Date(timeIntervalSince1970: 10) })
        #expect(photos.with { $0.copied } == ["a"])
    }

    @Test func deletesOnlyWhenBothSayYes() async throws {
        let model = model()
        await model.turnOn()
        photos.take("a", "b")
        await model.copy()
        #expect(model.deletable.isEmpty)
        #expect(await model.delete() == nil && photos.with { $0.deleted.isEmpty })
        await model.setOffersToDelete(true)
        #expect(model.deletable == ["a", "b"])
        photos.with { $0.saysYes = false }
        #expect(await model.delete() == nil)
        #expect(model.deletable == ["a", "b"] && photos.with { $0.deleted.isEmpty })
        photos.with { $0.saysYes = true }
        #expect(await model.delete() == nil)
        #expect(model.deletable.isEmpty && photos.with { $0.deleted } == ["a", "b"])
        // They stay in the library.
        await model.copy()
        #expect(try await count == 2)
    }
}
