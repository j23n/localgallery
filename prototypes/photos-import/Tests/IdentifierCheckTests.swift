import Foundation
import Testing
@testable import PhotosImportProbe

struct IdentifierCheckTests {
    @Test func comparesTwoDevices() throws {
        let mac = Fingerprints(device: "Mac", albums: ["1", "2", "3"], recipes: ["a": "x", "b": "y", "c": "z"], originals: ["a": "o"])
        let phone = Fingerprints(device: "iPhone", albums: ["2", "3", "4", "5"], recipes: ["a": "x", "b": "other"], originals: ["a": "o"])
        // What the other device saved.
        let read = try JSONDecoder().decode(Fingerprints.self, from: JSONEncoder().encode(phone))
        #expect(IdentifierCheck.compare(mac, read).lines == [
            "Albums and folders with the same identifier: 2", "Only on Mac: 1", "Only on iPhone: 2",
            "Edit recipes: 2 on both, 1 the same, 1 different", "Originals: 1 on both, 1 the same, 0 different",
        ])
    }
}
