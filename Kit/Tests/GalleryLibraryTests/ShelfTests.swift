import Foundation
@testable import GalleryLibrary
import Testing

@Suite struct ShelfTests {
    @Test func aPictureStaysUntilNobodyNeedsIt() throws {
        let world = try World(), library = world.folder.appendingPathComponent("Mac"), secrets = MemorySecrets()
        let shelf = try SealedShelf(of: library, secrets: secrets)
        #expect(shelf.picture("one") == nil && !shelf.has("one"))
        try shelf.keepOnly([])
        try shelf.keep(Data("first face".utf8), as: "one")
        try shelf.keep(Data("second face".utf8), as: "two")
        // The app started again.
        let again = try SealedShelf(of: library, secrets: secrets)
        #expect(again.picture("one") == Data("first face".utf8) && again.has("two"))
        try again.keepOnly(["two", "three"])
        #expect(!again.has("one") && again.picture("two") == Data("second face".utf8))
    }

    @Test func nobodyElseCanReadIt() throws {
        let world = try World(), library = world.folder.appendingPathComponent("Mac")
        let shelf = try SealedShelf(of: library, secrets: MemorySecrets())
        try shelf.keep(Data("first face".utf8), as: "photo:one")
        try shelf.keep(Data("second face".utf8), as: "photo:two")
        let folder = SealedShelf.folder(of: library), files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(files.count == 2)
        for file in files {
            #expect(!file.contains("photo"))
            #expect(try Data(contentsOf: folder.appendingPathComponent(file)).range(of: Data("face".utf8)) == nil)
        }
        // One in the place of another doesn't open, nor does one with another key.
        try FileManager.default.removeItem(at: folder.appendingPathComponent(files[0]))
        try FileManager.default.copyItem(at: folder.appendingPathComponent(files[1]), to: folder.appendingPathComponent(files[0]))
        #expect([shelf.picture("photo:one"), shelf.picture("photo:two")].compactMap(\.self).count == 1)
        let other = try SealedShelf(of: library, secrets: MemorySecrets())
        #expect(other.picture("photo:one") == nil && other.picture("photo:two") == nil)
    }
}
