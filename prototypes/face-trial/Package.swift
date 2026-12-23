// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FaceTrial",
    platforms: [.macOS("26.0")],
    targets: [
        // The arithmetic around the models. Builds everywhere.
        .target(name: "FaceCore"),
        // Reads photos and runs the models. Needs a Mac.
        .target(name: "FaceModels", dependencies: ["FaceCore"]),
        .executableTarget(name: "facetrial", dependencies: ["FaceCore", "FaceModels"]),
        .testTarget(name: "FaceCoreTests", dependencies: ["FaceCore"]),
        .testTarget(name: "FaceModelsTests", dependencies: ["FaceCore", "FaceModels"], resources: [.copy("Files")]),
    ]
)
