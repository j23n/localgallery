# The new LocalGallery

One app for iPhone, iPad and Mac. Its library is in the app, encrypted, and syncs between your devices with [SyncKit](https://github.com/j23n/synckit). `Sources/` has the screens, and `../Kit` has everything below them.

The devices meet in iCloud when the app is signed with your team. Otherwise they meet in a folder on the Mac, `/Users/Shared/LocalGallery Test`. An app in a simulator can use it too, so one Mac is enough to try sync.

**Only use copies of photos.** The format can still change, and nobody outside has reviewed SyncKit. The keys of the test libraries are in a file next to them.

## Try it without iCloud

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

## Try it with iCloud

You need a paid Apple developer account, and two devices that are signed in to the same iCloud account.

1. **Name your team.** Make the file `App/Signing.xcconfig` with the line `DEVELOPMENT_TEAM = ` and your team's ID, which is under *Membership details* on [developer.apple.com/account](https://developer.apple.com/account). Git ignores the file.
2. **Run it on the Mac.** Run `xcodegen` in `App/`, open `LocalGallery.xcodeproj` and run the app on *My Mac*. The first time, Xcode registers the app and its iCloud container, `iCloud.com.j23n.localgallery`.
3. **Run it on the iPhone.** Connect it, choose it in Xcode and run the app there too.
4. **Start a library** on the Mac and add the iPhone, as in the test without iCloud.

Then see that:

- A favorite on one device shows on the other within a few seconds while both are open, or within a minute if the push is lost.
- Two edits of one photo, made with both devices in airplane mode, become a question on both.
- An original that's only in iCloud opens on the iPhone.
- After you delete the app's data in the iPhone's iCloud settings, both devices ask before they upload it again.

An app from Xcode uses the container's development environment. Apps from TestFlight and the App Store use another one, which is empty at first and needs the schema: deploy it in the [CloudKit Console](https://icloud.developer.apple.com) before the first TestFlight build.

`run.sh` ignores the team, so its test libraries never get to iCloud.

## Work on it

Run `xcodegen` in `App/` and open `LocalGallery.xcodeproj`. The launch arguments are in `Sources/Library/Libraries.swift` and `Launch.swift`; `-library sample` opens drawn sample photos.

## What's missing

- Uploading while the app is closed. An iPhone sends large files only while it's open.
- Freeing up space on a device whose photos are all in iCloud.
- Tags and faces that the app finds itself, and memories.
- Importing a library from Apple's Photos app.
