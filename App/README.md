# The new LocalGallery

One app for iPhone, iPad and Mac. Its library is in the app, encrypted, and syncs between your devices with [SyncKit](https://github.com/j23n/synckit). `Sources/` has the screens, and `../Kit` has everything below them.

For now the devices don't meet in iCloud but in a folder on the Mac, `/Users/Shared/LocalGallery Test`. An app in a simulator can use it too, so one Mac is enough to try sync. **Only use copies of photos:** the keys of these test libraries are in a file next to them, and the format can still change.

## Try it

You need Xcode 26 or newer with an iOS simulator. In the repository's folder:

```sh
App/tools/run.sh mac            # on this Mac
App/tools/run.sh iphone         # in an iPhone simulator, as a second device
App/tools/run.sh ipad           # in an iPad simulator, as another device
App/tools/run.sh mac Second     # or a second device on this Mac
App/tools/run.sh reset          # deletes the test libraries
```

1. **Start a library.** On the Mac, choose *Start empty*. The app shows a recovery code; go on with *I Saved It*. Then import some photos, or drag files or a folder into the window.
2. **Add the second device.** On the Mac, open *LocalGallery > Settings* and choose *Add a Device*. On the second device, choose *Join from another device* and enter the code. Check that both show the same number, and approve it on both. The photos appear after a few seconds.
3. **Make a conflict.** Open *Sync and Devices* on both and turn off *Connected to the other devices*. Edit the same photo on both, such as a crop on one and black and white on the other. Turn the switch on again on both. The question appears on both, and one answer settles it everywhere.

Other conflicts to try: a different date or caption on each device, or a photo deleted on one and edited on the other.

To work on the app, run `xcodegen` in `App/` and open `LocalGallery.xcodeproj`. The launch arguments are in `Sources/Library/Libraries.swift` and `Launch.swift`; `-library sample` opens drawn sample photos.

## Place names

A photo's place shows the nearest town, and a search finds photos by town and country. The names come from a list of 170,000 towns in the app, made from [GeoNames](https://www.geonames.org) data (`Kit/tools/towns.py`), so no place leaves the device.

## Get your files out

- **A few photos:** *Select*, then the export button. *Share* hands them to another app, *Export to a Folder* copies them.
- **An album or a folder of albums:** *Export* in its menu.
- **The whole library:** *Export Everything* in *Sync and Devices*, or in the Mac's *File* menu.

Originals come out as they went in, with their Live Photo video and RAW file. An edited photo gets a second file, such as `IMG_1 edited.jpg`. The tags, people, caption, date and place are in an `.xmp` file next to each photo, which most photo apps read; a favorite has five stars there. *Export Everything* sorts the photos into folders by year and month and writes a text file for each album with the paths of its photos. It leaves out Recently Deleted, and nothing it writes is encrypted. No file in the folder is ever replaced.

## What's missing

- Sync through iCloud. An app on a real iPhone is on its own until then.
- Tags and faces that the app finds itself, and memories.
- Importing a library from Apple's Photos app.
