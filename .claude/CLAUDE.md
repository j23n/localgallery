@../.apple-ci/claude/j23n.md
@../.apple-ci/claude/apps.md
@../.apple-ci/claude/synckit.md

# Pellicola

A photo library for iPhone, iPad and Mac. The library is in the app, encrypted, and syncs between one person's devices with [SyncKit](https://github.com/j23n/synckit). `App/README.md` explains how to run it and what's missing.

## Where things are

- **`project.yml`** is the source of the Xcode project. `xcodegen` writes `LocalGallery.xcodeproj` next to it, which Git ignores. `git pull`, `xcodegen` and a build in Xcode give the whole app.
- **`App/`** has the screens: one SwiftUI target for iOS 26 and macOS 26, laid out by width.
  - `Sources/Library/Libraries.swift` is the one place that decides which library the app opens. `Launch.swift` has the launch arguments.
  - The sync screens are SyncKit's (`SyncKitUI`). `AppModel` runs them with a `SyncModel`, and `Sources/Settings/SyncPage.swift` adds what this app has to say there. Change what they say or do in SyncKit, not here.
  - `Sources/Import/ApplePhotos.swift` reads Apple Photos. It's the only file that knows PhotoKit; `OutsideLibrary` in `GalleryModel` is what the import sees. `NewPhotos.swift` next to it copies new photos on iPhone and iPad.
  - `Sources/PeopleApp/PeopleModel.swift` links people in the library to those in the People app.
  - `Sources/MissingPlaces/` has the photos without a place. Nothing gets a place before the person confirms it. `MissingPlacesModel` writes what they confirmed, and undoes it.
  - `Sources/Import/Look.swift` says how the app is doing with faces and tags. `ActivityWindow.swift` shows it on the Mac, `ActivityPage.swift` on iPhone and iPad.
  - `Sources/Edit/Renderer.swift` applies an edit's steps with Core Image.
  - `Widgets/` is the widgets' own target. `Widgets/Shared/` is in the app too. `Sources/Library/WidgetPublisher.swift` leaves the photos for them.
  - `Files/` is the extension that shows photos in the Files app, on iPhone and iPad. `Sources/Files/PhotosInFiles.swift` leaves the copies for it.
  - `Extensions/ExtensionPlace.swift` says where the app leaves files for the widgets and for that extension. It's in all three targets.
  - `Signing/Signing.xcconfig` turns on iCloud when there's a team. It reads the team from `Signing.xcconfig` at the root, and before that from `App/Signing.xcconfig`, if there's one. Git ignores both. Never commit a team.
- **`Kit/`** is a Swift package with everything below the screens:
  - `GalleryModel`: value types and the `Library` protocol, which the screens use. `LibraryIndex` is what the screens look up in the library's state. `WaitingChanges` shows a change before the library has made it: a new `LibraryChange` says in `LibraryState.after` what it does, or that it waits. Foundation only.
  - `GalleryLibrary`: the library on SyncKit. Its documents are the truth, and the state for the screens is worked out from them. `Catalog` keeps most of that in an encrypted database (`CatalogIndex`, on SQLCipher), so that a start reads only what changed, and in memory only what the screens show and a `PhotoNote` for each photo. A new field in an entry (`PhotoEntry`, `AlbumEntry`, `PersonEntry`) needs nothing: another version of the app reads everything again. A new field of `PhotoNote` needs a line in its reader and writer, and another `CatalogIndex.format`. `KeptState` keeps what the screens showed last, and the app opens with it while the rest loads (`OpeningLibrary`). It's written by hand: a new field of `Photo` or `Album` needs a line there and another `KeptState.format`, and a test says so. `LibrarySync` is what the shared sync screens need from it.
  - `GalleryFaces`: finds faces with two Core ML models. Its README names them and their licenses.
  - `GalleryTags`: finds tags with SigLIP 2, a Core ML model in `App/Resources`, and the system's classifier. `Tags/tags.txt` is the list of tags. Its README says how to change it.
  - `GalleryPlaces`: names for places, from a list of towns in the app that `tools/towns.py` makes. Also sorts photos by town and country, and into pins for the map. `MissingPlaces` works out where photos without a place were taken, and `MissingGroupDetails` a group's days and its timeline. `WorldData.swift` has the outlines of all countries for the small map, made by `tools/world.py`.
  - `GalleryWidgets`: what the app hands to its widgets, sealed. The widgets don't open the library.
  - `GalleryFiles`: the same for the Files app, and `FilesProvider`, which does the extension's work.
  - `GalleryPeople`: what this app and the People app leave for each other. `docs/PEOPLE.md` describes the files, and a change needs both apps.
  - `GallerySealed`: the folder with a key of its own that all three use.
  - `GalleryMemories`: finds trips, busy days, albums and this day in earlier years, and picks some for each day.
  - `GallerySample`: a library in memory with drawn photos and every kind of conflict.
- **`site/`** is the website. A push to `main` that changes it publishes it. Read `site/README.md` first.
- **`prototypes/photos-import/`** is a separate app that tests how to import an Apple Photos library.
- **`prototypes/face-trial/`** shows how well the face models sort a folder of photos into people. It only reads the photos.
- **`scripts/`** has what `App/tools/` and CI share.

## Commands

| Command | What it does |
| --- | --- |
| `App/tools/run.sh mac main -library sample` | Runs the app with sample photos |
| `make test` | Tests the package, on a Mac or on Linux |
| `make test-app` | Tests the app on the Mac and in a simulator; `test-app-mac` and `test-app-ios` do one of them |
| `make screenshots` | Then takes pictures of it |

The app itself builds only on a Mac. CI builds and tests it on `main`, and on a pull request with the label `ci:mac`.

## Rules

- **People see "Pellicola", and the code says "LocalGallery".** Every text for people, the app's file and its process are called Pellicola. The repository, the Xcode project, the targets, the module and every identifier are called LocalGallery.
- **Never rename what stored data depends on:** the bundle IDs, the app group, the iCloud container, the Keychain names, the `SyncApp`'s ID, the folder `LocalGallery` in Application Support and the folder `LocalGallery Sync` (`placeName`). Installed apps and synced devices find their data by them.
- **Edits never change an original.** An edit is a list of steps beside it.
- **Each change to the library is one transaction in SyncKit** (`SyncedLibrary+Changes.swift`).
- **Photos and places stay on the device or go out encrypted.** Tell another service about them only when the person asks for it.
- **Only drawn photos and people** in samples, tests, screenshots and the website. This repository is public.
- Swift 6 language mode, and Swift Testing for tests.
- The app has no FeedbackKit and no TestFlight workflow, so those shared rules don't apply.
- SyncKit is pinned by commit in `Kit/Package.swift`.
- Docs and comments describe what the code does now, in short, plain sentences. No plans or roadmaps.
- **No comment behind a command that people paste,** in docs or in a message to the owner. zsh hands its words to the command as arguments, so `rm -rf x  # in App/` deletes `App/` too.
