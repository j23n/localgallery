import Foundation
import GalleryModel
import GallerySealed

/// The files that the app leaves for the widgets, sealed with a key that only
/// the two have. It isn't one of the library's keys.
public struct WidgetStore: Sendable {
    private static let contentName = "content"

    private let folder: SealedFolder

    /// - Parameter key: 32 random bytes.
    public init(folder: URL, key: Data) { self.folder = SealedFolder(folder, key: key) }

    // MARK: Reading

    /// Nil when the app has left nothing yet, or this key doesn't open it.
    public func content() -> WidgetContent? {
        guard let data = try? folder.read(Self.contentName) else { return nil }
        return try? JSONDecoder().decode(WidgetContent.self, from: data)
    }

    public func picture(of photo: WidgetPhoto) throws -> Data { try folder.read(photo.picture) }

    // MARK: Writing

    /// Brings the files up to date with the plan, and deletes those that no
    /// widget needs anymore.
    /// - Parameter picture: makes the picture of a photo as it's shown now. A
    ///   photo whose picture fails is left out.
    /// - Returns: whether anything changed.
    public func write(_ plan: WidgetPlan, picture: (Photo) async throws -> Data) async throws -> Bool {
        try folder.prepare()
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
        if isNew { try folder.write(JSONEncoder().encode(content), as: Self.contentName) }
        // Only now, because a widget may still read what was there before.
        let memories = (content.memories ?? [:]).values.joined().map(\.photo)
        let needed = (Array(content.photos.values.joined()) + memories).map(\.picture)
        try folder.removeAll(except: Set(needed).union([Self.contentName]))
        return isNew
    }

    /// Writes a photo's picture unless it's there. Nil when it can't be made.
    private func write(_ photo: Photo, picture: (Photo) async throws -> Data) async throws -> WidgetPhoto? {
        try Task.checkCancellation()
        let name = name(of: photo)
        if !folder.has(name) {
            guard let data = try? await picture(photo) else { return nil }
            try folder.write(data, as: name)
        }
        return WidgetPhoto(id: photo.id, picture: name, taken: photo.taken)
    }

    /// Another version or size of the photo has another name.
    private func name(of photo: Photo) -> String {
        folder.name(for: "\(photo.id) \(photo.shownEdit ?? "") \(photo.widgetSize?.longestSide ?? 0)")
    }
}
