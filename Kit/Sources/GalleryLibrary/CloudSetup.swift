import Foundation
import GalleryModel
import SyncKit

/// What only a store in iCloud needs.
public protocol CloudStore: ObjectStore {
    /// Has iCloud wake the app when another device writes something.
    func subscribe() async throws
    /// Goes on after `CloudDataCleared` or `CloudAccountChanged`.
    func startAgain() async throws
}

extension CloudKitObjectStore: CloudStore {}

#if canImport(CloudKit)
extension LibraryConfiguration {
    /// A library that syncs through iCloud. The app must be signed for the
    /// container, or CloudKit stops it.
    ///
    /// - Parameters:
    ///   - container: the iCloud container, such as `iCloud.com.example.app`.
    ///   - profile: names this device's own copy, so that two copies of the app
    ///     on one Mac are two devices.
    ///   - home: where the copies go, one folder for each profile.
    public static func cloud(container: String, profile: String, home: URL, deviceName: String, deviceKind: Device.Kind, reader: any MediaReader,
                             renderer: @escaping PictureRenderer, tagger: (any PhotoTagger)? = nil,
                             faceFinder: (any FaceFinder)? = nil) -> LibraryConfiguration {
        let name = profile.replacingOccurrences(of: "/", with: "-"), folder = home.appendingPathComponent(name).appendingPathComponent("Library")
        let secrets = KeychainSecrets(service: container + "/" + name)
        var result = LibraryConfiguration(
            folder: folder, store: CloudKitObjectStore(container: container, folder: folder, secrets: secrets), secrets: secrets,
            deviceName: deviceName, deviceKind: deviceKind, reader: reader, renderer: renderer, tagger: tagger, faceFinder: faceFinder)
        // A push says when there's something new. This is for those that are lost.
        result.syncInterval = .seconds(60)
        result.pollInterval = .seconds(3)
        return result
    }
}
#endif
