import Crypto
import Foundation
import GalleryModel

/// The files that the app leaves for the widgets, sealed with a key that only
/// the two have. It isn't one of the library's keys.
public struct WidgetStore: Sendable {
    private static let contentName = "content"

    private let folder: URL
    private let key: SymmetricKey

    /// - Parameter key: 32 random bytes.
    public init(folder: URL, key: Data) {
        self.folder = folder
        self.key = SymmetricKey(data: key)
    }

    public static func newKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    // MARK: Reading

    /// Nil when the app has left nothing yet, or this key doesn't open it.
    public func content() -> WidgetContent? {
        guard let data = try? open(Self.contentName) else { return nil }
        return try? JSONDecoder().decode(WidgetContent.self, from: data)
    }

    public func picture(of photo: WidgetPhoto) throws -> Data { try open(photo.picture) }

    // MARK: Writing

    /// Brings the files up to date with the plan, and deletes those that no
    /// widget needs anymore.
    /// - Parameter picture: makes the picture of a photo as it's shown now. A
    ///   photo whose picture fails is left out.
    /// - Returns: whether anything changed.
    public func write(_ plan: WidgetPlan, picture: (Photo) async throws -> Data) async throws -> Bool {
        try prepare()
        var content = WidgetContent(choices: plan.choices)
        for (choice, photos) in plan.photos {
            var written: [WidgetPhoto] = []
            for photo in photos {
                if let photo = try await write(photo, picture: picture) { written.append(photo) }
            }
            content.photos[choice] = written
        }
        if let days = plan.memories {
            var written: [String: [WidgetMemory]] = [:]
            for (day, memories) in days {
                for memory in memories {
                    guard let photo = try await write(memory.photo, picture: picture) else { continue }
                    written[day, default: []].append(
                        WidgetMemory(id: memory.id, title: memory.title, dates: memory.dates, photo: photo))
                }
            }
            content.memories = written
        }
        let isNew = content != self.content()
        if isNew { try seal(JSONEncoder().encode(content), as: Self.contentName) }
        // Only now, because a widget may still read what was there before.
        let memories = (content.memories ?? [:]).values.joined().map(\.photo)
        let needed = (Array(content.photos.values.joined()) + memories).map(\.picture)
        try removeAll(except: Set(needed).union([Self.contentName]))
        return isNew
    }

    /// Writes a photo's picture unless it's there. Nil when it can't be made.
    private func write(_ photo: Photo, picture: (Photo) async throws -> Data) async throws -> WidgetPhoto? {
        try Task.checkCancellation()
        let name = name(of: photo)
        if !FileManager.default.fileExists(atPath: url(name).path) {
            guard let data = try? await picture(photo) else { return nil }
            try seal(data, as: name)
        }
        return WidgetPhoto(id: photo.id, picture: name, taken: photo.taken)
    }

    /// Deletes everything in a store's folder.
    public static func clear(_ folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Files

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Another version or size of the photo has another name. The names say
    /// nothing without the key.
    private func name(of photo: Photo) -> String {
        let text = "\(photo.id) \(photo.shownEdit ?? "") \(photo.widgetSize?.longestSide ?? 0)"
        let code = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)
        return code.prefix(16).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
            // A backup doesn't have the key.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = folder
            try folder.setResourceValues(values)
        #endif
    }

    /// Each file is sealed with its name, so one can't take the place of another.
    private func seal(_ data: Data, as name: String) throws {
        let nonce = AES.GCM.Nonce()
        let box = try AES.GCM.seal(data, using: key, nonce: nonce, authenticating: Data(name.utf8))
        #if os(iOS)
            let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
            let options: Data.WritingOptions = .atomic
        #endif
        try (Data(nonce) + box.ciphertext + box.tag).write(to: url(name), options: options)
    }

    private func open(_ name: String) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url(name)))
        return try AES.GCM.open(box, using: key, authenticating: Data(name.utf8))
    }

    private func removeAll(except names: Set<String>) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !names.contains(name) {
            try FileManager.default.removeItem(at: url(name))
        }
    }
}
