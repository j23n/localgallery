# Photos import probe

A small app that answers what Apple's documentation leaves open about importing an Apple Photos library. It isn't part of LocalGallery, and it goes away once the questions are answered.

It never edits a library. It has no permission to use the network itself, but Photos downloads originals for it in steps 3 and 4 and may keep them on the device. The results hold counts, sizes, times and error codes. The file for comparing devices holds only digests.

## Run it on a Mac

You need macOS 27, Xcode 27 and XcodeGen. Without XcodeGen, run `scripts/install_xcodegen.sh` first, which puts it in `~/.local/bin`, and call it as `~/.local/bin/xcodegen` below.

```sh
cd prototypes/photos-import
xcodegen
open PhotosImportProbe.xcodeproj
```

Run the **ProbeMac** scheme and allow full access to Photos. Photos leaves hidden photos out while its Hidden album is locked. To count them, first turn that lock off in Photos' settings.

1. **Scan the library** counts keywords, captions and files without a known size.
2. **Read Photos' database** asks you to pick the library, usually *Photos Library* in Pictures. It copies the database, counts people, faces and titles in the copy, and deletes the copy. Do this after the scan, so that it can compare the two.
3. **Test downloads from iCloud** looks for up to 20 originals that are only in iCloud, downloads them and checks whether they stay on the Mac.
4. **Read identifiers** takes digests of the identifiers of albums and photos, and of some edits and originals.

**Save results** writes everything on the screen to a text file.

## Compare with an iPhone

This needs an iPhone with iOS 27 and the same iCloud Photos library. Choose the **ProbePhone** scheme, pick your team under *Signing & Capabilities*, and run it on the iPhone. Don't commit the team.

On the iPhone, run step 4 and save the identifiers to iCloud Drive or send them by AirDrop. On the Mac, run step 4 and choose **Compare with another device's identifiers**.
