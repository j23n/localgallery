import Foundation
import SyncKit

/// Where the library syncs: iCloud, or the folder or account that the person
/// chose instead.
extension LibraryConfiguration {
    /// The app's own folder in the one that the person picks, or in their
    /// account. Every device looks for this name, so it never changes, also when
    /// the app is called something else.
    static let placeName = "LocalGallery Sync"

    /// `nil` in a test, whose devices meet in a folder that it names.
    var places: SyncPlaceStore? { store as? SyncPlaceStore }

    /// Whether there's a place to sync with now. A build that isn't signed for
    /// iCloud has none until the person chooses one.
    var hasStore: Bool { places?.hasStore ?? true }

    /// Whether the store can say that it has all of a file. Most folders can't,
    /// because the files in them may never leave this device. Then every file
    /// stays here.
    var confirmsUploads: Bool {
        guard let places, places.isFolder else { return true }
        return places.folder?.tellsUploads ?? false
    }
}
