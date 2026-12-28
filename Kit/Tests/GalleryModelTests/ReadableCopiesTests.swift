import Foundation
import Testing

@testable import GalleryModel

@Suite struct ReadableCopiesTests {
    @Test func onlyOldCopiesGo() throws {
        let manager = FileManager.default, place = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: place) }
        let old = ReadableCopies.newFolder(in: place), oldImport = ReadableCopies.newFolder("import", in: place)
        let new = ReadableCopies.newFolder(in: place), other = place.appendingPathComponent("Other")
        #expect(oldImport.lastPathComponent.hasPrefix("LocalGallery-import-"))
        let now = Date.now
        for (folder, hours) in [(old, 25.0), (oldImport, 25), (new, 23), (other, 25)] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("photo".utf8).write(to: folder.appendingPathComponent("IMG_1.JPG"))
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(-hours * 3600)], ofItemAtPath: folder.path)
        }
        ReadableCopies.deleteOld(in: place, now: now)
        #expect(Set(try manager.contentsOfDirectory(atPath: place.path)) == [new.lastPathComponent, other.lastPathComponent])
    }
}
