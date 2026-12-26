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
    ///   - defaults: keeps which place the person chose instead of iCloud.
    public static func cloud(container: String, profile: String, home: URL, defaults: UserDefaults, deviceName: String, deviceKind: Device.Kind, reader: any MediaReader,
                             renderer: @escaping PictureRenderer, tagger: (any PhotoTagger)? = nil,
                             faceFinder: (any FaceFinder)? = nil) -> LibraryConfiguration {
        let name = profile.replacingOccurrences(of: "/", with: "-"), home = home.appendingPathComponent(name)
        let folder = home.appendingPathComponent("Library")
        // A build without a team has no container, so every build that comes here
        // has a provisioning profile. It may use the device's Keychain.
        let secrets = KeychainSecretStore(service: container + "/" + name)
        let cloud = CloudKitObjectStore(container: container, folder: folder, secrets: secrets)
        // Google Drive and OneDrive show once the app has client IDs for them.
        let services = SyncServices(folder: home.appendingPathComponent("Service"), secrets: secrets, deviceName: "LocalGallery (\(deviceName))")
        var result = LibraryConfiguration(
            folder: folder, store: SyncPlaceStore(cloud: cloud, folderName: placeName, reach: PickedFolderReach(), services: services, defaults: defaults),
            secrets: secrets, deviceName: deviceName, deviceKind: deviceKind, reader: reader, renderer: renderer, tagger: tagger, faceFinder: faceFinder)
        result.cloud = cloud
        return result
    }
}
#endif
