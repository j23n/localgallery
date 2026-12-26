# LocalGallery

A photo library for iPhone, iPad and Mac. It keeps your photos in the app, encrypted, and syncs them between your devices with end-to-end encryption. You can get every photo back out as a normal file.

[See what it looks like](https://j23n.github.io/localgallery/).

> **Early.** There's nothing to download yet, and the way the library is stored can still change. Only use copies of your photos.

## Build it

You need a Mac with macOS 26, Xcode 26 or newer, and XcodeGen 2.45.1 or newer, which `brew install xcodegen` installs and `brew upgrade xcodegen` updates. Run this in your clone, the first time and after every change on GitHub:

```sh
git pull
xcodegen
open LocalGallery.xcodeproj
```

Then choose *My Mac* or an iPhone or iPad in Xcode, and run the app. The first build takes a few minutes. To look around with drawn sample photos instead of your own, run `App/tools/run.sh mac main -library sample`.

To sync through iCloud, the app needs your Apple developer team. [App/README.md](App/README.md) says how to name it once for your Mac. It also explains how to try sync without iCloud and get your files out, and lists what's missing.

## What's here

| Folder | What it has |
| --- | --- |
| [App](App) | The app's screens, its tests and the scripts to run it |
| [Kit](Kit) | The library below the screens, on [SyncKit](https://github.com/j23n/synckit) |
| [site](site) | The [website](https://j23n.github.io/localgallery/) |
| [prototypes/photos-import](prototypes/photos-import) | A small app that tests how to import an Apple Photos library |
| [scripts](scripts) | Helpers that the app and CI share |

## More

- [Contributing](CONTRIBUTING.md)
- [What the library puts into SyncKit](docs/LIBRARY.md)
- [How AI is used here](docs/AI_DISCLAIMER.md)
- License: [MPL-2.0](LICENSE)
