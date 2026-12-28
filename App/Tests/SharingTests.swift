import Foundation
import GalleryModel
import GallerySample
import Testing
import os

@testable import LocalGallery

@MainActor struct SharingTests {
    private struct Broken: Error {}

    private let sharing = Sharing()

    private func sample(_ ids: String...) async throws -> [SharedPhoto] {
        let library = try await openSample()
        return try ids.map { SharedPhoto(photo: try #require(library.index.photos["photo:" + $0]), library: library.library) }
    }

    private func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private func wait(until fits: () -> Bool) async throws {
        for _ in 0..<1000 where !fits() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(fits())
    }

    @Test func theSheetOpensOnceEveryFileIsReady() async throws {
        let photos = try await sample("snow", "lake", "mist")
        var files: [URL] = []
        sharing.start(photos) { new, _ in files = new } failed: { Issue.record($0) }
        #expect(sharing.progress == Sharing.Progress(total: 3, downloads: false))
        await sharing.finish()
        // In the photos' order. The lake is shown with an edit.
        #expect(files.map(\.lastPathComponent).enumerated().allSatisfy { index, name in
            let own = URL(filePath: photos[index].photo.name)
            return name == (index == 1 ? own.deletingPathExtension().lastPathComponent + " edited.jpg" : own.lastPathComponent)
        })
        #expect(files.count == 3 && files.allSatisfy(isThere))
        #expect(sharing.progress == nil && !sharing.isSlow)
    }

    @Test func theCopiesGoWhenNothingWasSharedOrWithTheNextShare() async throws {
        let photos = try await sample("snow")
        var files: [URL] = [], dropped: (@MainActor () -> Void)?
        let show: @MainActor ([URL], @escaping @MainActor () -> Void) -> Void = { files += $0; dropped = $1 }
        sharing.start(photos, show: show) { Issue.record($0) }
        await sharing.finish()
        // The first was shared, so the other app may still read it.
        #expect(isThere(files[0]))
        sharing.start(photos, show: show) { Issue.record($0) }
        await sharing.finish()
        #expect(files.count == 2 && !isThere(files[0]) && isThere(files[1]))
        dropped?()
        try await wait { !isThere(files[1]) }
    }

    @Test func aSlowOneSaysHowFarItIsAndCanBeStopped() async throws {
        var photos = try await sample("snow", "mist")
        photos = photos.map {
            var photo = $0.photo
            photo.onDevice = .thumb
            return SharedPhoto(photo: photo, library: $0.library)
        }
        let made = OSAllocatedUnfairLock<URL?>(initialState: nil), first = photos[0].photo.id
        sharing.start(photos) { photo in
            guard photo.photo.id == first else {
                try await Task.sleep(for: .seconds(600))
                throw Broken()
            }
            let file = try await photo.file()
            made.withLock { $0 = file }
            return file
        } show: { _, _ in
            Issue.record("Nothing to show")
        } failed: {
            Issue.record($0)
        }
        #expect(sharing.progress?.title == "Downloading 1 of 2" && !sharing.isSlow)
        try await wait { sharing.isSlow && sharing.progress?.done == 1 }
        #expect(sharing.progress?.title == "Downloading 2 of 2")
        sharing.stop()
        await sharing.finish()
        #expect(sharing.progress == nil && !sharing.isSlow)
        #expect(!isThere(try #require(made.withLock { $0 })))
    }

    @Test func oneThatFailsStopsTheOthers() async throws {
        let photos = try await sample("snow", "mist"), first = photos[0].photo.id
        var failure: (any Error)?
        sharing.start(photos) { photo in
            if photo.photo.id == first { throw LibraryError.notReachable }
            try await Task.sleep(for: .seconds(600))
            throw Broken()
        } show: { _, _ in
            Issue.record("Nothing to show")
        } failed: {
            failure = $0
        }
        await sharing.finish()
        #expect(failure as? LibraryError == .notReachable)
    }
}
