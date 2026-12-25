import Foundation
import GalleryFiles
import GalleryModel
import GallerySample
import Testing

@testable import LocalGallery

/// Stands in for the Files app.
private actor FakeFilesApp: FilesApp {
    private(set) var isAdded = false
    private(set) var refreshes = 0
    private var fails = false

    func add() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        isAdded = true
    }
    func remove() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        isAdded = false
    }
    func refresh() { refreshes += 1 }
    func isTurnedOff() -> Bool { false }
    func fail(_ fails: Bool) { self.fails = fails }
}

@MainActor private final class Place {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let library: SampleLibrary
    let files = FakeFilesApp()

    var place: ExtensionPlace {
        ExtensionPlace(folder: root.appending(path: "Content"), key: .file(root.appending(path: "key")))
    }
    var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

    init() { library = SampleLibrary(filled: true, render: Renderer.jpeg) }

    /// The app, as after a launch.
    func open() -> PhotosInFiles { PhotosInFiles(library, in: place, files: files, defaults: defaults) }

    func content() throws -> FilesContent? {
        try place.key.read().flatMap { FilesStore(folder: place.folder, key: $0).content() }
    }

    func end() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor struct PhotosInFilesTests {
    @Test func nothingLeavesTheLibraryUntilItIsOn() async throws {
        let place = Place()
        defer { place.end() }
        let model = place.open()
        await model.finish()
        #expect(!model.isOn)
        #expect(!FileManager.default.fileExists(atPath: place.root.path))
        #expect(await !place.files.isAdded)
    }

    @Test func turnedOnItGivesCopiesAndTurnedOffItDeletesThem() async throws {
        let place = Place()
        defer { place.end() }
        let model = place.open()
        await model.turnOn()
        #expect(model.isOn && !model.isBusy && model.failure == nil)
        #expect(await place.files.isAdded)
        #expect(await place.files.refreshes > 0)
        let content = try #require(try place.content())
        #expect(!content.items(in: .recents, after: nil, most: 10).isEmpty)
        #expect(!content.items(in: .favorites, after: nil, most: 10).isEmpty)
        #expect(model.bytes == content.bytes && model.bytes > 0)

        await model.turnOff()
        #expect(!model.isOn && model.failure == nil && model.bytes == 0)
        #expect(await !place.files.isAdded)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.root.path) == [])
        model.stop()
    }

    @Test func itFollowsTheLibraryAlsoAfterALaunch() async throws {
        let place = Place()
        defer { place.end() }
        var model = place.open()
        await model.turnOn()
        model.stop()
        let photo = try #require(try place.content()?.items(in: .recents, after: nil, most: 1).first)
        let id = String(photo.id.dropFirst("recents/".count))
        try await place.library.perform(.setHidden([id], true))
        model = place.open()
        #expect(model.isOn)
        // The library says what's in it a moment after the launch.
        while try place.content()?.item(photo.id) != nil { try await Task.sleep(for: .milliseconds(20)) }
        await model.finish()
        #expect(try place.content()?.items.isEmpty == false)
        model.stop()
    }

    @Test func itStaysOffWhenTheFilesAppRefuses() async throws {
        let place = Place()
        defer { place.end() }
        await place.files.fail(true)
        let model = place.open()
        await model.turnOn()
        #expect(!model.isOn && !model.isBusy)
        #expect(model.failure != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.root.path) == [])
    }

    @Test func theCopiesGoAlsoWhenTheFilesAppFails() async throws {
        let place = Place()
        defer { place.end() }
        var model = place.open()
        await model.turnOn()
        await place.files.fail(true)
        await model.turnOff()
        #expect(!model.isOn && model.failure != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.root.path) == [])
        #expect(await place.files.isAdded)

        // The next launch takes it out of the Files app.
        await place.files.fail(false)
        model = place.open()
        for _ in 0..<500 where await place.files.isAdded { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await !place.files.isAdded)
        #expect(model.failure == nil)
    }
}
