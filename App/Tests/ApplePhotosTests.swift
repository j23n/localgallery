#if os(macOS) && compiler(>=6.4)
    import Foundation
    import GalleryModel
    import GallerySample
    import Photos
    import Testing
    import UniformTypeIdentifiers

    @testable import LocalGallery

    /// What the app makes of the files that Photos names. None of these tests
    /// reads a Photos library.
    struct ApplePhotosTests {
        @available(macOS 27, *)
        private func parts(
            _ resources: [ApplePhotos.Resource], isVideo: Bool = false, isEdited: Bool = false
        ) -> [OutsideFile.Part: String] {
            let files = ApplePhotos.files(resources, isVideo: isVideo, isEdited: isEdited)
            return Dictionary(uniqueKeysWithValues: files.map { ($0.file.part, resources[$0.index].name) })
        }

        @available(macOS 27, *)
        @Test func pairsAPictureWithItsRAWFile() {
            let jpeg = ApplePhotos.Resource(type: .photo, name: "a.jpg")
            let raw = ApplePhotos.Resource(type: .alternatePhoto, name: "a.dng", isRaw: true)
            #expect(parts([raw, jpeg]) == [.original: "a.jpg", .raw: "a.dng"])
            // The RAW file can be the main one.
            let main = ApplePhotos.Resource(type: .photo, name: "b.dng", isRaw: true)
            let other = ApplePhotos.Resource(type: .alternatePhoto, name: "b.jpg")
            #expect(parts([main, other]) == [.original: "b.jpg", .raw: "b.dng"])
            #expect(parts([main]) == [.original: "b.dng"])
        }

        @available(macOS 27, *)
        @Test func takesAnEditOnlyWhenThereIsOne() {
            let files: [ApplePhotos.Resource] = [
                .init(type: .photo, name: "a.heic"), .init(type: .pairedVideo, name: "a.mov"),
                .init(type: .fullSizePhoto, name: "full.heic"), .init(type: .fullSizePairedVideo, name: "full.mov"),
                .init(type: .adjustmentData, name: "edit.plist"),
                .init(type: .adjustmentBasePhoto, name: "base.heic"),
            ]
            #expect(parts(files) == [.original: "a.heic", .live: "a.mov"])
            #expect(
                parts(files, isEdited: true) == [
                    .original: "a.heic", .live: "a.mov", .edited: "full.heic", .editedLive: "full.mov",
                    .recipe: "edit.plist",
                ])
            let video: [ApplePhotos.Resource] = [
                .init(type: .video, name: "b.mov"), .init(type: .fullSizeVideo, name: "full.mov"),
            ]
            #expect(
                parts(video, isVideo: true, isEdited: true) == [.original: "b.mov", .edited: "full.mov"])
        }

        @available(macOS 27, *)
        @Test func givesEveryFileAnExtension() {
            #expect(ApplePhotos.name("IMG_1.HEIC", .heic) == "IMG_1.HEIC")
            #expect(ApplePhotos.name("Beach", .jpeg) == "Beach.jpeg")
            #expect(ApplePhotos.name("12.30 at the lake", .png) == "12.30 at the lake.png")
        }

        @available(macOS 27, *)
        @Test func knowsWhatOnlyTheNetworkHoldsUp() {
            #expect(ApplePhotos.isOffline(PHPhotosError(.networkAccessRequired)))
            #expect(ApplePhotos.isOffline(URLError(.notConnectedToInternet)))
            #expect(!ApplePhotos.isOffline(CocoaError(.fileWriteOutOfSpace)))
        }

        /// The window's steps, with drawn photos.
        @MainActor @Test func goesThroughTheSteps() async throws {
            let library = SampleLibrary(filled: false, render: Renderer.jpeg)
            let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
            let model = PhotosImport(from: SampleOutsideLibrary(), into: library, defaults: defaults)
            func wait() async throws {
                for _ in 0..<600 where model.isRunning { try await Task.sleep(for: .milliseconds(50)) }
                #expect(!model.isRunning && model.failure == nil)
            }
            model.look()
            try await wait()
            let contents = try #require(model.contents)
            #expect(!contents.photos.isEmpty && model.known.isEmpty)
            let album = try #require(contents.albums.first { $0.kind == .album })
            model.copy(album: album.id)
            #expect(model.isCopying && !model.isCopied)
            try await wait()
            #expect(model.isCopied && model.known.count == album.photos.count)
            model.copy()
            try await wait()
            model.compare()
            try await wait()
            #expect(model.check?.isComplete == true && model.step == .check)
        }
    }
#endif
