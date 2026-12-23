# LocalGallery

A photo library for iPhone, iPad and Mac. It keeps your photos in the app, encrypted, and syncs them between your devices with end-to-end encryption. You can get every photo back out as a normal file.

[See what it looks like](https://j23n.github.io/localgallery/).

> **Early.** There's nothing to download yet, and the way the library is stored can still change. Only use copies of your photos.

## Try it

You need a Mac with macOS 26 and Xcode 26 or newer. In this folder:

```sh
App/tools/run.sh mac       # on this Mac
App/tools/run.sh iphone    # in an iPhone simulator
App/tools/run.sh ipad      # in an iPad simulator
```

The first build takes a few minutes. Choose *Try sample photos* on the first screen to look around.

[App/README.md](App/README.md) explains how to connect two devices, sync through iCloud and get your files out. It also lists what's missing.

## Open it in Xcode

```sh
cd App
xcodegen
open LocalGallery.xcodeproj
```

If you don't have XcodeGen, run `brew install xcodegen` first.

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
- [How AI is used here](docs/AI_DISCLAIMER.md)
- License: [MPL-2.0](LICENSE)
