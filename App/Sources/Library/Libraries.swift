import Foundation
import GalleryFaces
import GalleryLibrary
import GalleryModel
import GalleryTags
import GallerySample
import SyncKitUI

#if os(iOS)
    import UIKit
#endif

/// The one place that decides which library the app opens.
///
/// Launch arguments, for trying it out:
/// - `-library sample` opens the sample photos, `-library sample-new` starts
///   at the first launch without anything, `-library sample-notices` has
///   something to tell about sync, `-library sample-faces` has faces without a
///   name, `-library sample-similar` has photos that look alike,
///   `-library sample-many-similar` has 500 groups of them,
///   `-library sample-missing` has photos without a place,
///   `-library sample-looking` is looking for faces and tags,
///   `-library sample-paused` has stopped halfway, and
///   `-library sample-uploading` is sending its photos to iCloud.
/// - `-library sample-large` has 50,000 photos and 300 albums, and
///   `-library sample-busy` also changes every few seconds.
/// - `-profile <name>` keeps a library of its own under that name, so a second
///   copy of the app on one Mac is a second device.
/// - `-store <folder>` is where the devices meet instead of in iCloud. Without
///   it, a build without a team syncs only through a folder that the person
///   picks.
@MainActor
enum Libraries {
    static var profile: String { UserDefaults.standard.string(forKey: "profile") ?? "main" }

    /// Takes this device offline, to try out conflicts. The samples don't use it.
    static let connection = TestConnection()

    /// What the shared sync screens say about the app.
    static let info = SyncAppInfo(
        name: "Pellicola", tagline: "Your photos, on your own devices", content: "photos", isPlural: true)

    static func source() -> LibrarySource {
        switch UserDefaults.standard.string(forKey: "library") {
        case "sample": .sample(.filled)
        case "sample-notices": .sample(.notices)
        case "sample-faces": .sample(.faces)
        case "sample-similar": .sample(.similar)
        case "sample-many-similar": .sample(.manySimilar)
        case "sample-missing": .sample(.missing)
        case "sample-looking": .sample(.looking)
        case "sample-paused": .sample(.paused)
        case "sample-uploading": .sample(.uploading)
        case "sample-large": .sample(.large)
        case "sample-busy": .sample(.busy)
        case "sample-new": .sample(.new)
        default: .synced(SyncedLibraryOpener(configuration))
        }
    }

    private static var configuration: LibraryConfiguration {
        var result = cloud ?? test
        // The number of commits, which is another one after each update.
        result.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return result
    }

    /// Where the sync screens keep what the person answered. Each profile is a
    /// device of its own, and a sample starts anew.
    static func answers(for source: LibrarySource) -> UserDefaults {
        guard case .sample = source else { return profileAnswers }
        let name = "com.j23n.localgallery.sample"
        UserDefaults.standard.removePersistentDomain(forName: name)
        return UserDefaults(suiteName: name) ?? .standard
    }

    private static var profileAnswers: UserDefaults {
        if profile == "main" { return .standard }
        return UserDefaults(suiteName: "com.j23n.localgallery.profile." + profile) ?? .standard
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

    /// Where new photos are copied from. A Mac takes no photos, and has the
    /// import instead.
    static func newPhotos(for library: any Library) -> (any WatchedOutsideLibrary)? {
        #if os(iOS)
            if library is SampleLibrary { return SampleNewPhotos() }
            return ApplePhotos()
        #else
            return nil
        #endif
    }

    /// Where names are suggested from. The samples have made-up contacts.
    static func addressBook(for source: LibrarySource) -> any AddressBook {
        if case .sample = source { SampleAddressBook() } else { SystemAddressBook() }
    }

    /// The People app. The samples have made-up people. Only the main library
    /// leaves something for it.
    static func peopleApp(for source: LibrarySource) -> (any PeopleApp)? {
        if case .sample = source { return SamplePeopleApp() }
        return profile == "main" ? SystemPeopleApp() : nil
    }

    /// Where the widgets get their photos from. They show the main library, or
    /// in a build without a team the sample photos too.
    static func widgets(for source: LibrarySource) -> WidgetPlace? {
        guard profile == "main" else { return nil }
        if case .sample = source, !ExtensionPlace.isTest { return nil }
        return .current
    }

    /// Shows photos in the Files app of an iPhone or iPad: those of the main
    /// library, or in a build without a team the sample photos too. A Mac has
    /// other ways to get a photo into an app.
    static func files(for source: LibrarySource, _ library: any Library, _ defaults: UserDefaults) -> PhotosInFiles? {
        #if os(iOS)
            guard profile == "main" else { return nil }
            if case .sample = source, !ExtensionPlace.isTest { return nil }
            return ExtensionPlace.named("Files").map {
                PhotosInFiles(library, in: $0, files: SystemFilesApp(), defaults: defaults)
            }
        #else
            return nil
        #endif
    }

    /// Whether the library can sync through iCloud.
    static var usesCloud: Bool { container != nil && store == nil }

    /// The iCloud container that the app is signed for. A build without a team
    /// has none, and CloudKit would stop it.
    private static var container: String? {
        let name = Bundle.main.object(forInfoDictionaryKey: "LocalGalleryCloudContainer") as? String
        return name.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether the devices meet in the folder that the app is told to use, to
    /// try sync out.
    static var usesFolder: Bool { store != nil }

    private static var store: URL? {
        UserDefaults.standard.string(forKey: "store").map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    private static var cloud: LibraryConfiguration? {
        guard usesCloud, let container else { return nil }
        return .cloud(
            container: container, profile: profile,
            home: .applicationSupportDirectory.appending(path: "LocalGallery", directoryHint: .isDirectory),
            defaults: profileAnswers, deviceName: deviceName, deviceKind: deviceKind, reader: SystemMediaReader(),
            renderer: Renderer.jpeg, tagger: tagger, faceFinder: ModelFaceFinder())
    }

    /// A build that can't use iCloud. Its devices meet in the folder that it's
    /// told to use, which the app in the simulator can reach too, or in one that
    /// the person picks.
    private static var test: LibraryConfiguration {
        .test(
            profile: profile,
            home: .applicationSupportDirectory.appending(path: "LocalGallery Test", directoryHint: .isDirectory),
            store: store, defaults: profileAnswers, connection: connection, deviceName: deviceName,
            deviceKind: deviceKind, reader: SystemMediaReader(), renderer: Renderer.jpeg, tagger: tagger,
            faceFinder: ModelFaceFinder())
    }

    /// Xcode compiles the model when it builds the app.
    private static var tagger: (any PhotoTagger)? {
        Bundle.main.url(forResource: "SigLIP2", withExtension: "mlmodelc").map { ModelTagger(model: $0) }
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
