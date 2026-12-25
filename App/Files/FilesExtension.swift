import FileProvider
import GalleryFiles

/// LocalGallery in the Files app, and wherever other apps let the person choose
/// a file. The system starts it when it needs it. `FilesProvider` does the work.
final class FilesExtension: FilesProvider {
    required init(domain: NSFileProviderDomain) {
        super.init(
            store: {
                guard let place = ExtensionPlace.named("Files") else { return nil }
                return try place.key.read().map { FilesStore(folder: place.folder, key: $0) }
            },
            temporary: {
                guard let manager = NSFileProviderManager(for: domain) else {
                    throw NSFileProviderError(.serverUnreachable)
                }
                return try manager.temporaryDirectoryURL()
            })
    }
}
