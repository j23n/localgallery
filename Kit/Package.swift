// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "GalleryModel", targets: ["GalleryModel"]),
    ],
    targets: [
        // What the screens and the library agree on: value types and two
        // protocols. Foundation only, so it builds everywhere.
        .target(name: "GalleryModel"),
    ]
)
