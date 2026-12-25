import Foundation
import GalleryModel

/// Stands in for Apple Photos on an iPhone: a few of the drawn photos are new
/// there.
public actor SampleNewPhotos: WatchedOutsideLibrary {
    private let all = SampleOutsideLibrary()
    private let count: Int
    private var deleted: Set<OutsidePhoto.ID> = []
    public private(set) var access: OutsideAccess

    public init(count: Int = 3, access: OutsideAccess = .notAsked) {
        self.count = count
        self.access = access
    }

    public func askForAccess() -> OutsideAccess {
        if access == .notAsked { access = .all }
        return access
    }

    public func contents(report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> OutsideContents {
        let photos = try await all.contents(report: report).photos
        return OutsideContents(photos: photos.prefix(count).filter { !deleted.contains($0.id) })
    }

    public func news(since start: Date, after mark: Data?) async throws -> OutsideNews {
        guard mark == nil else { return OutsideNews() }
        return try await OutsideNews(photos: Set(contents { _, _ in }.photos.map(\.id)))
    }

    public func photos(_ ids: Set<OutsidePhoto.ID>) async throws -> [OutsidePhoto] {
        try await contents { _, _ in }.photos.filter { ids.contains($0.id) }
    }

    public func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {
        try await all.copy(file, of: photo, to: url)
    }

    public func delete(_ ids: Set<OutsidePhoto.ID>) -> Bool {
        deleted.formUnion(ids)
        return true
    }
}
