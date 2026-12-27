import Foundation
import GalleryModel
@testable import GalleryLibrary
import Testing

@Suite struct LibraryExportTests {
    private func export(_ selection: ExportSelection, from library: SyncedLibrary, to folder: URL) async throws -> ExportProgress {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var last = ExportProgress(done: 0, total: 0, folder: folder)
        for try await progress in library.exportFiles(selection, to: folder) { last = progress }
        return last
    }

    @Test func whatGoesOutComesBackIn() async throws {
        let world = try World(), mac = try await world.first()
        let file = try world.file("in/a.jpg", "photo a")
        try world.file("in/a.NEF", "raw a")
        try world.file("in/a.mov", "live a")
        let id = try #require(try await mac.add(file.deletingLastPathComponent()).added.first)
        try await mac.perform(.addTag([id], "Objects/Dog & Cat"))
        try await mac.perform(.setCaption(id, "At <home>"))
        try await mac.perform(.saveEdit(id, EditSteps(mono: .init()), base: nil))
        let folder = world.folder.appendingPathComponent("out")
        #expect(try await export(.photos([id]), from: mac, to: folder) == ExportProgress(done: 1, total: 1, folder: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == ["a edited.jpg", "a edited.jpg.xmp", "a.NEF", "a.jpg", "a.jpg.xmp", "a.mov"])
        func text(_ name: String) throws -> String { String(decoding: try Data(contentsOf: folder.appendingPathComponent(name)), as: UTF8.self) }
        #expect(try text("a.jpg") == "photo a" && text("a.NEF") == "raw a" && text("a.mov") == "live a")
        #expect(try text("a edited.jpg").hasPrefix("photo a "))

        let otherWorld = try World(), elsewhere = try await otherWorld.first()
        _ = try await elsewhere.add(folder)
        let again = try #require(await elsewhere.state().photos.first { $0.name == "a.jpg" })
        #expect(again.id == id && again.tags == ["Objects/Dog & Cat"] && again.caption == "At <home>" && again.isLive && again.hasRaw)
    }

    @Test func aPhoneExportsWhatItDoesntKeep() async throws {
        let world = try World(), mac = try await world.first()
        let id = try #require(try await mac.add(world.file("a.jpg", "photo a")).added.first)
        try await mac.sync()
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        let folder = world.folder.appendingPathComponent("out"), progress = try await export(.everything, from: phone, to: folder)
        #expect(progress.done == 1 && progress.failed.isEmpty)
        let copy = progress.folder.appendingPathComponent("Photos/2026/2026-07/a.jpg")
        #expect(try Data(contentsOf: copy) == Data("photo a".utf8))
        #expect(await phone.state().photos.first { $0.id == id }?.onDevice == [.thumb, .preview])
    }

    @Test func aPhoneFetchesALiveVideoToPlayIt() async throws {
        let world = try World(), mac = try await world.first()
        let file = try world.file("in/a.jpg", "photo a")
        try world.file("in/a.mov", "live a")
        let id = try #require(try await mac.add(file.deletingLastPathComponent()).added.first)
        let phone = try await world.join("Phone", to: mac)
        try await world.settle(mac, phone)
        let photo = try #require(await phone.state().photos.first { $0.id == id })
        #expect(photo.playsLive && photo.onDevice == [.thumb, .preview])
        let video = try await phone.liveVideo(of: id)
        #expect(video.lastPathComponent == "a.mov")
        #expect(try Data(contentsOf: video) == Data("live a".utf8))
        // The original stays where it is.
        #expect(await phone.state().photos.first { $0.id == id }?.onDevice == [.thumb, .preview])
        await phone.release(video)
        #expect(!FileManager.default.fileExists(atPath: video.path))
    }
}
