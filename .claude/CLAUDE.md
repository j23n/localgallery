# LocalGallery

A photo library for iPhone, iPad and Mac. The library is in the app, encrypted, and syncs between one person's devices with [SyncKit](https://github.com/j23n/synckit). `App/README.md` explains how to run it and what's missing.

## Where things are

- **`project.yml`** is the source of the Xcode project. `xcodegen` writes `LocalGallery.xcodeproj` next to it, which Git ignores.
- **`App/`** has the screens: one SwiftUI target for iOS 26 and macOS 26, laid out by width.
  - `Sources/Library/Libraries.swift` is the one place that decides which library the app opens. `Launch.swift` has the launch arguments.
  - `Sources/Edit/Renderer.swift` applies an edit's steps with Core Image.
  - `Widgets/` is the widgets' own target. `Widgets/Shared/` is in the app too. `Sources/Library/WidgetPublisher.swift` leaves the photos for them.
  - `Signing/Signing.xcconfig` turns on iCloud when there's a team. The team is in `App/Signing.xcconfig`, which Git ignores. Never commit a team.
- **`Kit/`** is a Swift package with everything below the screens:
  - `GalleryModel`: value types and the `Library` protocol, which the screens use. Foundation only.
  - `GalleryLibrary`: the library on SyncKit. Its documents are the truth, and the state for the screens is worked out from them.
  - `GalleryPlaces`: names for places, from a list of towns in the app that `tools/towns.py` makes.
  - `GalleryWidgets`: what the app hands to its widgets, sealed. The widgets don't open the library.
  - `GallerySample`: a library in memory with drawn photos and every kind of conflict.
- **`site/`** is the website. A push to `main` that changes it publishes it. Read `site/README.md` first.
- **`prototypes/photos-import/`** is a separate app that tests how to import an Apple Photos library.
- **`scripts/`** has what `App/tools/` and CI share.

## Commands

| Command | What it does |
| --- | --- |
| `App/tools/run.sh mac main -library sample` | Runs the app with sample photos |
| `swift test --package-path Kit` | Tests the package on a Mac |
| `Kit/tools/test-linux.sh` | Tests the package on Linux |
| `xcodegen && App/tools/test.sh mac` | Tests the app on the Mac; `iphone` tests it in a simulator |

The app itself builds only on a Mac. The *App* workflow builds and tests it on pull requests, and takes screenshots.

## Rules

- **Edits never change an original.** An edit is a list of steps beside it.
- **Each change to the library is one transaction in SyncKit** (`SyncedLibrary+Changes.swift`).
- **Photos and places stay on the device or go out encrypted.** Tell another service about them only when the person asks for it.
- **Only drawn photos and people** in samples, tests, screenshots and the website. This repository is public.
- Swift 6 language mode, and Swift Testing for tests.
- SyncKit is pinned by commit in `Kit/Package.swift`.
- Docs and comments describe what the code does now, in short, plain sentences. No plans or roadmaps.
- **No comment behind a command that people paste,** in docs or in a message to the owner. zsh hands its words to the command as arguments, so `rm -rf x  # in App/` deletes `App/` too.
