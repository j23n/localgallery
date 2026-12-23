import Foundation
@testable import GalleryModel
import Testing

@Suite struct ExportTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func photo(_ id: String, _ name: String, day: Int = 1) -> Photo {
        // July 2026.
        Photo(id: id, name: name, width: 4, height: 3, added: .distantPast, taken: CaptureDate(date: Date(timeIntervalSince1970: 1_782_900_000 + Double(day) * 86400), offset: 7200))
    }

    /// Every file there, as paths below the folder.
    private func files() -> [String] {
        let all = (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []
        return all.filter { path in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path, isDirectory: &isFolder) && !isFolder.boolValue
        }.sorted()
    }

    private func text(_ path: String) throws -> String { String(decoding: try Data(contentsOf: folder.appendingPathComponent(path)), as: UTF8.self) }

    /// The files say which photo they're from.
    @discardableResult
    private func export(_ selection: ExportSelection, of state: LibraryState, failing: Set<String> = []) async throws -> ExportProgress {
        let exporter = Exporter(state: state, now: Date(timeIntervalSince1970: 1_798_000_000)) { photo in
            var files = [ExportFile(.original) { url in
                try Data(photo.id.utf8).write(to: url)
                if failing.contains(photo.id) { throw LibraryError.notReachable }
            }]
            if photo.isLive { files.append(ExportFile(.companion(fileExtension: "mov")) { try Data("live \(photo.id)".utf8).write(to: $0) }) }
            if photo.shownEdit != nil { files.append(ExportFile(.edited(fileExtension: "jpg")) { try Data("edited \(photo.id)".utf8).write(to: $0) }) }
            return files
        }
        let last = Last()
        try await exporter.export(selection, to: folder) { last.progress = $0 }
        return try #require(last.progress)
    }

    private final class Last: @unchecked Sendable { var progress: ExportProgress? }

    @Test func aPhotosFilesStayTogether() async throws {
        var one = photo("photo:1", "IMG_1.HEIC"), two = photo("photo:2", "img_1.heic")
        one.isLive = true
        two.shownEdit = "e"
        // One that's there from before.
        try Data("mine".utf8).write(to: folder.appendingPathComponent("IMG_1.txt"))
        let progress = try await export(.photos([one.id, two.id]), of: LibraryState(photos: [one, two]))
        #expect(progress == ExportProgress(done: 2, total: 2, folder: folder))
        #expect(files() == [
            "IMG_1 2.HEIC", "IMG_1 2.HEIC.xmp", "IMG_1 2.mov", "IMG_1.txt",
            "img_1 3 edited.jpg", "img_1 3 edited.jpg.xmp", "img_1 3.heic", "img_1 3.heic.xmp",
        ].sorted())
        #expect(try text("IMG_1.txt") == "mine")
        #expect(try text("img_1 3 edited.jpg") == "edited photo:2")
    }

    @Test func everythingGoesByMonthWithListsOfAlbums() async throws {
        let one = photo("photo:1", "a.jpg"), two = photo("photo:2", "b.jpg", day: 40)
        var hidden = photo("photo:3", "a.jpg", day: 2), trashed = photo("photo:4", "d.jpg")
        hidden.isHidden = true
        trashed.trashed = .now
        let state = LibraryState(photos: [two, hidden, one, trashed], albums: [
            Album(id: "album:t", name: "Trips", kind: .folder),
            Album(id: "album:r", name: "Rome: 1/2", parent: "album:t", photos: ["photo:2", "photo:1", "photo:4"]),
            Album(id: "album:s", name: "rome- 1-2", parent: "album:t", order: "z"),
        ])
        let progress = try await export(.everything, of: state)
        #expect(progress.total == 3 && progress.failed.isEmpty && progress.folder.lastPathComponent.hasPrefix("LocalGallery 2026-"))
        let top = progress.folder.lastPathComponent
        #expect(files() == [
            "Albums/Trips/Rome- 1-2.txt", "Albums/Trips/rome- 1-2 2.txt",
            "Photos/2026/2026-07/a 2.jpg", "Photos/2026/2026-07/a 2.jpg.xmp", "Photos/2026/2026-07/a.jpg", "Photos/2026/2026-07/a.jpg.xmp",
            "Photos/2026/2026-08/b.jpg", "Photos/2026/2026-08/b.jpg.xmp",
        ].map { top + "/" + $0 }.sorted())
        #expect(try text(top + "/Albums/Trips/Rome- 1-2.txt") == "Photos/2026/2026-08/b.jpg\nPhotos/2026/2026-07/a.jpg\n")
        // Again gives a second folder.
        #expect(try await export(.everything, of: state).folder.lastPathComponent == top + " 2")
    }

    @Test func aFolderHasItsAlbumsAsFolders() async throws {
        let one = photo("photo:1", "a.jpg")
        let state = LibraryState(photos: [one], albums: [
            Album(id: "album:t", name: "Trips", kind: .folder), Album(id: "album:i", name: "Italy", kind: .folder, parent: "album:t"),
            Album(id: "album:r", name: "Rome", parent: "album:i", photos: [one.id]),
        ])
        try await export(.album("album:t"), of: state)
        try await export(.album("album:r"), of: state)
        #expect(files() == ["Rome/a.jpg", "Rome/a.jpg.xmp", "Trips/Italy/Rome/a.jpg", "Trips/Italy/Rome/a.jpg.xmp"])
        await #expect(throws: LibraryError.notFound) { try await export(.album("album:x"), of: state) }
    }

    @Test func aFailedPhotoLeavesNothingAndTheOthersGoOn() async throws {
        let one = photo("photo:1", "a.jpg"), two = photo("photo:2", "b.jpg")
        let progress = try await export(.photos([one.id, two.id]), of: LibraryState(photos: [one, two]), failing: [one.id])
        #expect(progress.done == 2 && progress.failed.map(\.name) == ["a.jpg"])
        #expect(files() == ["b.jpg", "b.jpg.xmp"])
    }

    @Test func refusesWhenTheDiskIsTooSmall() async throws {
        var one = photo("photo:1", "a.jpg")
        one.originalBytes = .max / 2
        await #expect(throws: LibraryError.self) { try await export(.photos([one.id]), of: LibraryState(photos: [one])) }
        #expect(files().isEmpty)
    }

    @Test func namesWorkOnEveryDisk() {
        #expect(FileNames.clean("a/b:c?.jpg") == "a-b-c-.jpg")
        #expect(FileNames.clean(" .hidden. ") == "hidden")
        #expect(FileNames.clean("..") == "Untitled")
        let long = FileNames.clean(String(repeating: "é", count: 300) + ".jpeg")
        #expect(long.utf8.count <= 180 && long.hasSuffix("é.jpeg"))
    }

    @Test func sidecarSaysWhereAndWhen() {
        var one = photo("photo:1", "a.jpg")
        one.place = Place(latitude: 47.4565, longitude: -10.9999999999)
        one.isFavorite = true
        one.caption = "Tom & <Ada>\u{1}"
        let text = String(decoding: PhotoSidecar(one, people: []).data, as: UTF8.self)
        #expect(text.contains("<exif:GPSLatitude>47,27.390000N</exif:GPSLatitude>"))
        #expect(text.contains("<exif:GPSLongitude>11,0.000000W</exif:GPSLongitude>"))
        #expect(text.contains("<exif:DateTimeOriginal>2026-07-02T12:00:00+02:00</exif:DateTimeOriginal>"))
        #expect(text.contains("Tom &amp; &lt;Ada&gt;</rdf:li>") && text.contains("<xmp:Rating>5</xmp:Rating>"))
    }
}
