import Crypto
import Foundation
import GalleryModel
import SyncKit

/// Pictures in a folder next to the library, sealed with a key that only this
/// device has. They don't sync and aren't in a backup.
struct SealedShelf: PictureShelf {
    private static let secret = "localgallery/shelf"

    private let folder: URL
    private let key: SymmetricKey

    /// - Parameter library: the library's folder.
    init(of library: URL, secrets: any SecretStore) throws {
        folder = Self.folder(of: library)
        if let data = try secrets.read(Self.secret) { key = SymmetricKey(data: data) } else {
            key = SymmetricKey(size: .bits256)
            try secrets.write(Self.secret, key.withUnsafeBytes { Data($0) })
        }
    }

    static func folder(of library: URL) -> URL { library.deletingLastPathComponent().appendingPathComponent(library.lastPathComponent + ".pictures") }

    func picture(_ name: String) -> Data? {
        let file = file(name)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(file)), let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key, authenticating: Data(file.utf8))
    }

    func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(file(name)).path) }

    func keep(_ picture: Data, as name: String) throws {
        try prepare()
        let file = file(name), nonce = AES.GCM.Nonce()
        // With its name, so that one can't take the place of another.
        let box = try AES.GCM.seal(picture, using: key, nonce: nonce, authenticating: Data(file.utf8))
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        try (Data(nonce) + box.ciphertext + box.tag).write(to: folder.appendingPathComponent(file), options: options)
    }

    func keepOnly(_ names: Set<String>) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let needed = Set(names.map(file))
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !needed.contains(file) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    private func prepare() throws {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var values = URLResourceValues(), folder = folder
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
    }

    /// The names of the files say nothing without the key.
    private func file(_ name: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(name.utf8), using: key).prefix(16).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }
}
