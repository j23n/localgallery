// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Pinned by commit, because SyncKit has no releases yet. On Linux, where
// Automerge has to be built first, tools/test-linux.sh sets SYNCKIT_PATH to a
// prepared copy.
let synckit: Package.Dependency = if let path = ProcessInfo.processInfo.environment["SYNCKIT_PATH"] {
    .package(name: "synckit", path: path)
} else {
    .package(url: "https://github.com/j23n/synckit.git", revision: "5ba607fa3802dff9ecbcf669b3632bd5b194519d")
}

// Also in a debug build, such as one from Xcode. Without it, one photo takes
// seconds to look at, and comparing the faces of a large library takes an hour.
let fast: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

let package = Package(
    name: "Kit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "GalleryModel", targets: ["GalleryModel"]),
        .library(name: "GalleryPlaces", targets: ["GalleryPlaces"]),
        .library(name: "GalleryMemories", targets: ["GalleryMemories"]),
        .library(name: "GallerySample", targets: ["GallerySample"]),
        .library(name: "GalleryLibrary", targets: ["GalleryLibrary"]),
        .library(name: "GalleryFaces", targets: ["GalleryFaces"]),
        .library(name: "GalleryTags", targets: ["GalleryTags"]),
        .library(name: "GalleryWidgets", targets: ["GalleryWidgets"]),
        .library(name: "GalleryFiles", targets: ["GalleryFiles"]),
        .library(name: "GallerySealed", targets: ["GallerySealed"]),
        .library(name: "GalleryPeople", targets: ["GalleryPeople"]),
    ],
    dependencies: [
        synckit,
        .package(url: "https://github.com/automerge/automerge-swift.git", exact: "0.7.2"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.4.0"),
        // The same as SyncKit's.
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift.git", from: "4.22.0"),
    ],
    targets: [
        // What the screens and the library agree on: value types and two
        // protocols. Foundation only, so it builds everywhere.
        .target(name: "GalleryModel"),
        // Names for places, from a list of towns.
        .target(name: "GalleryPlaces", dependencies: ["GalleryModel"], resources: [.copy("Towns")]),
        .testTarget(name: "GalleryPlacesTests", dependencies: ["GalleryModel", "GalleryPlaces"]),
        // Trips, busy days, albums and past years, picked for each day.
        .target(name: "GalleryMemories", dependencies: ["GalleryModel", "GalleryPlaces"]),
        .testTarget(name: "GalleryMemoriesTests", dependencies: ["GalleryModel", "GalleryMemories", "GallerySample"]),
        // The library on SyncKit: documents, pictures, conflicts, devices.
        .target(
            name: "GalleryLibrary",
            dependencies: [
                "GalleryModel",
                .product(name: "SyncKit", package: "synckit"),
                // The shared screens. Here is what they need from the library.
                .product(name: "SyncKitUI", package: "synckit"),
                .product(name: "Automerge", package: "automerge-swift"),
                .product(name: "Crypto", package: "swift-crypto"),
                .target(name: "CCipher", condition: .when(platforms: [.linux])),
                .product(name: "SQLCipher", package: "SQLCipher.swift", condition: .when(platforms: [.iOS, .macOS])),
            ],
            swiftSettings: fast
        ),
        // SQLCipher on Linux: Ubuntu's libsqlcipher-dev.
        .systemLibrary(name: "CCipher", providers: [.apt(["libsqlcipher-dev"])]),
        .testTarget(name: "GalleryLibraryTests", dependencies: ["GalleryLibrary"]),
        // Finds faces, with two Core ML models that the README names.
        .target(name: "GalleryFaces", dependencies: ["GalleryModel", "GalleryLibrary"], exclude: ["README.md"], resources: [.copy("Models")], swiftSettings: fast),
        .testTarget(name: "GalleryFacesTests", dependencies: ["GalleryFaces", "GalleryLibrary", "GalleryModel", "GallerySample"]),
        // Finds tags, with a Core ML model that the app brings and a list of tags.
        .target(name: "GalleryTags", dependencies: ["GalleryLibrary"], exclude: ["README.md"], resources: [.copy("Tags")], swiftSettings: fast),
        .testTarget(name: "GalleryTagsTests", dependencies: ["GalleryLibrary", "GallerySample", "GalleryTags"], resources: [.copy("Numbers")]),
        // A folder with a key of its own, for what the app hands to its
        // extensions. They don't use SyncKit, because they get little memory.
        .target(name: "GallerySealed", dependencies: [.product(name: "Crypto", package: "swift-crypto")]),
        .testTarget(name: "GallerySealedTests", dependencies: ["GallerySealed"]),
        // What the app hands to its widgets.
        .target(name: "GalleryWidgets", dependencies: ["GalleryModel", "GallerySealed"]),
        .testTarget(name: "GalleryWidgetsTests", dependencies: ["GalleryModel", "GallerySealed", "GalleryWidgets"]),
        // What the app hands to the Files app, and the extension that shows it there.
        .target(name: "GalleryFiles", dependencies: ["GalleryModel", "GallerySealed"]),
        .testTarget(name: "GalleryFilesTests", dependencies: ["GalleryFiles", "GalleryModel", "GallerySealed"]),
        // What the app and the People app leave for each other.
        .target(name: "GalleryPeople", dependencies: ["GalleryModel", "GallerySealed", "GalleryWidgets", .product(name: "Crypto", package: "swift-crypto")]),
        .testTarget(
            name: "GalleryPeopleTests",
            dependencies: ["GalleryModel", "GalleryPeople", "GallerySealed", .product(name: "Crypto", package: "swift-crypto")]),
        // A library in memory with drawn photos, to try the screens without a
        // real one. Its sync ends in a temporary folder.
        .target(name: "GallerySample", dependencies: ["GalleryModel", .product(name: "SyncKit", package: "synckit"), .product(name: "SyncKitUI", package: "synckit")], resources: [.copy("Pictures")]),
        .testTarget(name: "GalleryModelTests", dependencies: ["GalleryModel"]),
        .testTarget(name: "GallerySampleTests", dependencies: ["GalleryModel", "GalleryPlaces", "GallerySample", .product(name: "SyncKitUI", package: "synckit")]),
    ]
)
