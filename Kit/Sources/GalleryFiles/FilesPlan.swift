import Foundation
import GalleryModel

/// The folders of LocalGallery in the Files app.
public enum FilesFolder: String, Codable, Hashable, Sendable, CaseIterable {
    case recents, favorites

    public var name: String {
        switch self {
        case .recents: "Recents"
        case .favorites: "Favorites"
        }
    }
}

/// Which photos and videos should be in the Files app, as the library is now.
public struct FilesPlan: Hashable, Sendable {
    /// How many photos a folder has.
    public static let mostPhotos = 100
    /// How much room the copies take together.
    public static let mostBytes: Int64 = 1_000_000_000
    /// A longer video would take the room of many photos.
    public static let largestFile: Int64 = 250_000_000

    /// The newest first.
    public var photos: [FilesFolder: [Photo]]

    /// - Parameter room: how many bytes the copies may take on this device.
    public init(_ state: LibraryState, room: Int64 = mostBytes) {
        let hidden = Set(state.people.filter(\.isHidden).map(\.id))
        // One whose original isn't on this device isn't worth a download that
        // nobody asked for.
        let photos = state.photos.browsable.filter { photo in
            photo.onDevice.contains(.original) && photo.originalBytes <= Self.largestFile
                && !photo.people.contains(where: hidden.contains)
        }
        .sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        var left = min(room, Self.mostBytes)
        var taken: Set<EntityID> = []
        func pick(_ photos: [Photo]) -> [Photo] {
            var picked: [Photo] = []
            for photo in photos.prefix(Self.mostPhotos) {
                if !taken.contains(photo.id) {
                    // The rest are older. A small one among them would leave a gap.
                    guard photo.originalBytes <= left else { break }
                    left -= photo.originalBytes
                    taken.insert(photo.id)
                }
                picked.append(photo)
            }
            return picked
        }
        self.photos = [.recents: pick(photos)]
        self.photos[.favorites] = pick(photos.filter(\.isFavorite))
    }
}
