// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "GalleryModel", targets: ["GalleryModel"]),
        .library(name: "GallerySample", targets: ["GallerySample"]),
    ],
    targets: [
        // What the screens and the library agree on: value types and two
        // protocols. Foundation only, so it builds everywhere.
        .target(name: "GalleryModel"),
        // A library in memory with drawn photos, to try the screens without a
        // real one.
        .target(name: "GallerySample", dependencies: ["GalleryModel"], resources: [.copy("Pictures")]),
        .testTarget(name: "GalleryModelTests", dependencies: ["GalleryModel"]),
        .testTarget(name: "GallerySampleTests", dependencies: ["GalleryModel", "GallerySample"]),
    ]
)
