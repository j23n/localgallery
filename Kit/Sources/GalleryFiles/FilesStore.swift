import Foundation
import GalleryModel
import GallerySealed

/// The copies that the app leaves for the Files app, sealed with a key that
/// only the two have.
public struct FilesStore: Sendable {
    /// A photo as a file for other apps.
    public struct Copy: Sendable {
        public var file: URL
        /// A small JPEG.
        public var picture: Data

        public init(file: URL, picture: Data) {
            self.file = file
            self.picture = picture
        }
    }

    private static let contentName = "content"
    /// So many new files are shown at once, while more are on their way.
    private static let batch = 10

    private let folder: SealedFolder

    /// - Parameter key: 32 random bytes.
    public init(folder: URL, key: Data) { self.folder = SealedFolder(folder, key: key) }

    /// Deletes everything in a store's folder.
    public static func clear(_ folder: URL) throws { try SealedFolder.clear(folder) }

    // MARK: Reading

    /// Nil when the app has left nothing yet, or this key doesn't open it.
    public func content() -> FilesContent? {
        guard let data = try? folder.read(Self.contentName) else { return nil }
        return try? JSONDecoder().decode(FilesContent.self, from: data)
    }

    public func picture(of item: FilesItem) throws -> Data { try folder.read(item.picture) }

    /// Writes a readable copy.
    public func copy(_ item: FilesItem, to file: URL, while goesOn: () -> Bool = { true }) throws {
        try folder.copy(item.file, bytes: item.bytes, to: file, while: goesOn)
    }

    // MARK: Writing

    /// Brings the files up to date with the plan, and deletes those that aren't
    /// in it anymore. One that's stopped goes on with the files it has.
    /// - Parameters:
    ///   - copy: makes the file of a photo as it's shown now. A photo whose
    ///     file fails is left out.
    ///   - release: takes the file back.
    ///   - changed: what's here is different now, so the Files app should look.
    public func write(
        _ plan: FilesPlan, copy: (Photo) async throws -> Copy, release: (Copy) async -> Void,
        changed: () async throws -> Void
    ) async throws {
        try folder.prepare()
        var content = content()
        // The Files app reads an empty one too.
        if content == nil {
            let new = FilesContent()
            try save(new)
            content = new
        }
        guard var content else { return }
        /// By photo: what's here, also an earlier version until the new one is.
        var made = Dictionary(
            content.items.filter { folder.has($0.file) && folder.has($0.picture) }.map { (Self.photo(of: $0.id), $0) },
            uniquingKeysWith: { first, _ in first })
        func publish() async throws {
            guard content.replace(with: Self.items(plan, made)) else { return }
            try save(content)
            try await changed()
        }
        try await publish()
        var isNew = 0
        var seen: Set<EntityID> = []
        for photo in FilesFolder.allCases.flatMap({ plan.photos[$0] ?? [] }) where seen.insert(photo.id).inserted {
            try Task.checkCancellation()
            let name = folder.name(for: "\(photo.id) \(photo.shownEdit ?? "")")
            if made[photo.id]?.file == name { continue }
            do {
                let copy = try await copy(photo)
                do {
                    made[photo.id] = try item(photo, copy, name)
                    await release(copy)
                } catch {
                    await release(copy)
                    throw error
                }
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                made[photo.id] = nil
                continue
            }
            isNew += 1
            if isNew % Self.batch == 0 { try await publish() }
        }
        try await publish()
        // Only now, because the Files app may still read what was there before.
        try folder.removeAll(except: Set(content.items.flatMap { [$0.file, $0.picture] } + [Self.contentName]))
    }

    private func item(_ photo: Photo, _ copy: Copy, _ name: String) throws -> FilesItem {
        let picture = name + "-small"
        try folder.write(copy.picture, as: picture)
        return FilesItem(
            id: "", folder: .recents, name: "", ownName: copy.file.lastPathComponent,
            bytes: try folder.write(contentsOf: copy.file, as: name), date: photo.sortDate, file: name,
            picture: picture, version: 0)
    }

    private func save(_ content: FilesContent) throws {
        try folder.write(JSONEncoder().encode(content), as: Self.contentName)
    }

    /// The items of the plan whose files are here.
    private static func items(_ plan: FilesPlan, _ made: [EntityID: FilesItem]) -> [FilesItem] {
        FilesFolder.allCases.flatMap { folder in
            var names: Set<String> = []
            // The oldest keeps its name, so a new photo doesn't rename others.
            return (plan.photos[folder] ?? []).reversed().compactMap { photo -> FilesItem? in
                guard let copy = made[photo.id] else { return nil }
                return FilesItem(
                    id: "\(folder.rawValue)/\(photo.id)", folder: folder, name: free(copy.ownName, &names),
                    ownName: copy.ownName, bytes: copy.bytes, date: photo.sortDate, file: copy.file,
                    picture: copy.picture, version: 0)
            }
        }
    }

    private static func photo(of item: String) -> EntityID {
        item.split(separator: "/", maxSplits: 1).last.map(String.init) ?? item
    }

    /// `IMG_1 2.HEIC` when there's an `IMG_1.HEIC` already.
    private static func free(_ name: String, _ taken: inout Set<String>) -> String {
        let file = URL(fileURLWithPath: name)
        let base = file.deletingPathExtension().lastPathComponent, type = file.pathExtension
        var free = name, number = 2
        while !taken.insert(free.lowercased()).inserted {
            free = type.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(type)"
            number += 1
        }
        return free
    }
}
