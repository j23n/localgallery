import Foundation
import GalleryFaces
import GalleryLibrary
import GalleryModel
import GallerySample

#if os(iOS)
    import UIKit
#endif

/// The one place that decides which library the app opens.
///
/// Launch arguments, for trying it out:
/// - `-library sample` opens the sample photos, `-library sample-new` starts
///   at the first launch without anything, `-library sample-notices` has
///   something to tell about sync, and `-library sample-faces` has faces
///   without a name.
/// - `-profile <name>` keeps a library of its own under that name, so a second
///   copy of the app on one Mac is a second device.
/// - `-store <folder>` is where the devices meet instead of in iCloud.
@MainActor
enum Libraries {
    static var profile: String { UserDefaults.standard.string(forKey: "profile") ?? "main" }

    /// Takes this device offline, to try out conflicts. The samples don't use it.
    static let connection = TestConnection()

    static func opener() -> any LibraryOpener {
        switch UserDefaults.standard.string(forKey: "library") {
        case "sample": sample()
        case "sample-notices":
            SampleOpener(
                startsFilled: true,
                notices: [
                    .held(id: "old", name: "Old iPhone"), .disputed, .recoveryCodeChanged, .tooLarge(["Lake Eibsee"]),
                ], render: Renderer.jpeg)
        case "sample-faces": SampleOpener(startsFilled: true, findsFaces: true, render: Renderer.jpeg)
        case "sample-new": SampleOpener(startsFilled: false, render: Renderer.jpeg)
        default: SyncedLibraryOpener(cloud ?? test)
        }
    }

    /// Whether there's a Photos library that this app can read.
    static var canImportPhotos: Bool {
        #if os(macOS) && compiler(>=6.4)
            if #available(macOS 27, *) { return true }
        #endif
        return false
    }

    /// Where an import comes from. The samples have a library of drawn photos.
    static func outside(for library: any Library) -> (any OutsideLibrary)? {
        #if os(macOS) && compiler(>=6.4)
            if library is SampleLibrary { return SampleOutsideLibrary() }
            if #available(macOS 27, *) { return ApplePhotos() }
        #endif
        return nil
    }

    /// Where the widgets get their photos from. They show the main library, or
    /// in a build without a team the sample photos too.
    static func widgets(for opener: any LibraryOpener) -> WidgetPlace? {
        guard profile == "main", opener is SyncedLibraryOpener || WidgetPlace.isTest else { return nil }
        return .current
    }

    /// Whether the devices meet in iCloud.
    static var usesCloud: Bool { container != nil && store == nil }

    /// The iCloud container that the app is signed for. A build without a team
    /// has none, and CloudKit would stop it.
    private static var container: String? {
        let name = Bundle.main.object(forInfoDictionaryKey: "LocalGalleryCloudContainer") as? String
        return name.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static var store: URL? {
        UserDefaults.standard.string(forKey: "store").map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    private static var cloud: LibraryConfiguration? {
        guard usesCloud, let container else { return nil }
        return .cloud(
            container: container, profile: profile,
            home: .applicationSupportDirectory.appending(path: "LocalGallery", directoryHint: .isDirectory),
            deviceName: deviceName, deviceKind: deviceKind, reader: SystemMediaReader(), renderer: Renderer.jpeg,
            tagger: SystemTagger(), faceFinder: ModelFaceFinder())
    }

    /// For the button on the first launch.
    static func sample() -> any LibraryOpener { SampleOpener(startsFilled: true, render: Renderer.jpeg) }

    /// Without iCloud, the devices meet in a folder on the Mac. The app in the
    /// simulator can use it too.
    private static var test: LibraryConfiguration {
        let home = URL.applicationSupportDirectory.appending(path: "LocalGallery Test", directoryHint: .isDirectory)
        #if os(macOS) || targetEnvironment(simulator)
            let shared = URL(filePath: "/Users/Shared/LocalGallery Test", directoryHint: .isDirectory)
        #else
            // Nobody else sees this one, so an iPhone is on its own.
            let shared = home.appending(path: "Store", directoryHint: .isDirectory)
        #endif
        return .test(
            profile: profile, home: home, store: store ?? shared, connection: connection, deviceName: deviceName,
            deviceKind: deviceKind, reader: SystemMediaReader(), renderer: Renderer.jpeg, tagger: SystemTagger(),
            faceFinder: ModelFaceFinder())
    }

    private static var deviceName: String {
        #if os(macOS)
            let name = Host.current().localizedName ?? "Mac"
        #else
            let name = UIDevice.current.name
        #endif
        return profile == "main" ? name : "\(name) (\(profile))"
    }

    private static var deviceKind: Device.Kind {
        #if os(macOS)
            return .mac
        #else
            return UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
        #endif
    }
}
