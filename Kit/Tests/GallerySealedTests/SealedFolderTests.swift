import Foundation
import Testing

@testable import GallerySealed

/// A sealed folder with a readable one next to it, which go away with it.
private final class Place {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder: SealedFolder
    var sealed: URL { root.appendingPathComponent("Sealed") }

    init() throws {
        folder = SealedFolder(root.appendingPathComponent("Sealed"), key: SealedKey.new())
        try folder.prepare()
    }

    func file(_ name: String) -> URL { root.appendingPathComponent(name) }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private func bytes(_ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) }) }

@Test(arguments: [0, 1, SealedFolder.part - 1, SealedFolder.part, SealedFolder.part + 1, 3 * SealedFolder.part])
func aLargeFileComesBackAsItWas(_ count: Int) throws {
    let place = try Place()
    let data = bytes(count)
    try data.write(to: place.file("in"))
    #expect(try place.folder.write(contentsOf: place.file("in"), as: "a") == Int64(count))
    try place.folder.copy("a", bytes: Int64(count), to: place.file("out"))
    #expect(try Data(contentsOf: place.file("out")) == data)
    if count > 100 {
        #expect(try Data(contentsOf: place.sealed.appendingPathComponent("a")).range(of: data.prefix(100)) == nil)
    }
}

@Test func aLargeFileThatChangedIsRefused() throws {
    let place = try Place()
    let part = SealedFolder.part, count = Int64(2 * part + 10)
    try bytes(Int(count)).write(to: place.file("in"))
    _ = try place.folder.write(contentsOf: place.file("in"), as: "a")
    let url = place.sealed.appendingPathComponent("a"), good = try Data(contentsOf: url)
    func isRefused(_ data: Data, bytes: Int64 = count, as name: String = "a") throws -> Bool {
        try data.write(to: place.sealed.appendingPathComponent(name))
        do {
            try place.folder.copy(name, bytes: bytes, to: place.file("out"))
            return false
        } catch {
            return !FileManager.default.fileExists(atPath: place.file("out").path)
        }
    }
    let sealedPart = part + 28
    var flipped = good
    flipped[sealedPart + 100] ^= 1
    #expect(try isRefused(flipped))
    // Cut off, in another order, said to be shorter, and under another name.
    #expect(try isRefused(good.prefix(2 * sealedPart)))
    let swapped = good[sealedPart..<2 * sealedPart] + good[..<sealedPart] + good[(2 * sealedPart)...]
    #expect(try isRefused(Data(swapped)))
    #expect(try isRefused(good, bytes: Int64(2 * part)))
    #expect(try isRefused(good, as: "b"))
    #expect(try !isRefused(good))
}

@Test func aCopyCanBeStopped() throws {
    let place = try Place()
    try bytes(3 * SealedFolder.part).write(to: place.file("in"))
    let count = try place.folder.write(contentsOf: place.file("in"), as: "a")
    var parts = 0
    #expect(throws: CancellationError.self) {
        try place.folder.copy("a", bytes: count, to: place.file("out")) {
            parts += 1
            return parts < 2
        }
    }
    #expect(!FileManager.default.fileExists(atPath: place.file("out").path))
}

@Test func aDeletedKeyIsGone() throws {
    let place = try Place()
    let key = SealedKey.file(place.file("Keys/key"))
    let made = try key.readOrMake()
    try key.delete()
    try key.delete()
    #expect(try key.read() == nil)
    #expect(try key.readOrMake() != made)
}
