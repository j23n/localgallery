# The app

One app for iPhone, iPad and Mac. Its library is in the app, encrypted, and syncs between your devices with [SyncKit](https://github.com/j23n/synckit). `Sources/` has the screens, and `../Kit` has everything below them.

The devices meet in iCloud when the app is signed with your team. Otherwise they meet in a folder on the Mac, `/Users/Shared/LocalGallery Test`. An app in a simulator can use it too, so one Mac is enough to try sync.

**Only use copies of photos.** The format can still change, and nobody outside has reviewed SyncKit. The keys of the test libraries are in a file next to them.

## Try it without iCloud

You need Xcode 26 or newer with an iOS simulator. In the repository's folder, run the app on this Mac, and in an iPhone simulator as a second device:

```sh
App/tools/run.sh mac
App/tools/run.sh iphone
```

The script can do more:

| Command | What it does |
| --- | --- |
| `App/tools/run.sh ipad` | Runs the app in an iPad simulator, as another device |
| `App/tools/run.sh mac Second` | Runs it once more on this Mac, as another device |
| `App/tools/run.sh reset` | Deletes the test libraries |

1. **Start a library.** On the Mac, choose *Start empty*. The app shows a recovery code; go on with *I Saved It*. Then import some photos, or drag files or a folder into the window.
2. **Add the second device.** On the Mac, open *LocalGallery > Settings* and choose *Add a Device*. On the second device, choose *Join from another device* and enter the code. Check that both show the same number, and approve it on both. The photos appear after a few seconds.
3. **Make a conflict.** Open *Sync and Devices* on both and turn off *Connected to the other devices*. Edit the same photo on both, such as a crop on one and black and white on the other. Turn the switch on again on both. The question appears on both, and one answer settles it everywhere.

Other conflicts to try: a different date or caption on each device, a photo deleted on one and edited on the other, or one erased from *Recently Deleted* on one and restored on the other.

## Try it with iCloud

You need a paid Apple developer account, and two devices that are signed in to the same iCloud account.

1. **Name your team.** Run `make signing TEAM=` with your team's ID, which is under *Membership details* on [developer.apple.com/account](https://developer.apple.com/account). It writes `App/Signing.xcconfig`, which Git ignores.
2. **Run it on the Mac.** Run `make project`, open `LocalGallery.xcodeproj` and run the app on *My Mac*. The first time, Xcode registers the app and its iCloud container, `iCloud.com.j23n.localgallery`.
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

Run `make project` and open `LocalGallery.xcodeproj`. The launch arguments are in `Sources/Library/Libraries.swift` and `Launch.swift`; `-library sample` opens drawn sample photos.

## People

A photo's details list who is on it. Type a name there to add someone, whether or not their face shows. *Name Faces* in the photo's menu shows the marked faces: click one to name it, change the name or say who it isn't. To mark another, drag a box around it or click it. Then the person's picture in *People* shows that face.

The app can find faces itself. It asks once, in *People*, and a switch in *Sync and Devices* changes the answer. Then it looks at each photo once, on the device that imports it or while the app is open, and puts faces that look alike together. *People* asks who they are. From then on it names that person on other photos too: such a name has a question mark in *Name Faces* and lighter text in the details. A person's page has a button to check them all. A no stays, and the app doesn't name that face the same way again.

Everything happens on your devices, with two small models in `../Kit/Sources/GalleryFaces`. What a face looks like is kept as 128 numbers, which sync encrypted. When you turn finding off or erase a photo, its numbers are deleted on all devices. The names that the app gives aren't stored; each device works them out. `Kit/Sources/GalleryLibrary/FaceSorter.swift` has the limits for when two faces count as one person.

## Tags

The app finds tags such as *Animals › Dog* or *Nature › Beach* with the image classifier that's part of the system, so nothing leaves the device for them. The device that imports a photo looks at it once, and the tags sync. Photos that nobody has looked at get their tags while the app is open. In a photo's details, found tags are lighter than your own. Remove one, and it doesn't come back.

`Kit/Sources/GalleryLibrary/TagNames.swift` lists the classifier's labels that become tags, and what they're called. After a change there, raise `Tags.version`, and the app looks at every photo again. A switch in *Sync and Devices* turns finding off for the whole library and hides what it found.

## Place names

A photo's place shows the nearest town, and a search finds photos by town and country. A larger town is found by its names in other languages too, such as Köln by *Cologne*. The names come from a list of 170,000 towns in the app, made from [GeoNames](https://www.geonames.org) data (`Kit/tools/towns.py`), so no place leaves the device for them. A map does need Apple's map service, which learns the area. That's why a photo's details show it only after a click on *Show on a Map*.

## Memories

*Collections* shows up to eight memories each day: the photos of this day in earlier years, trips, days at home with many photos, and albums. *See All* has every trip, busy day and album. A memory opens with its photos, and *Play* shows them one after the other.

- **A trip** is a time away from home. Home is wherever there are photos from many days over half a year or longer, so nobody has to set it.
- **An album** with mostly the same photos gives a trip its name. Otherwise the towns and countries do.
- **Not in memories:** hidden photos, photos without a date, and photos of people you hid.
- **Hide a memory** in its menu, and it's hidden on all your devices. *See All* can bring it back.

Each device works them out from the same library. So every device shows the same ones, and no photo or place leaves it for them. A test library with few photos has memories too, from four photos on. `-library sample -today 2027-10-10` shows those of another day.

## Get your files out

- **A few photos:** *Select*, then the export button. *Share* hands them to another app, *Export to a Folder* copies them.
- **An album or a folder of albums:** *Export* in its menu.
- **The whole library:** *Export Everything* in *Sync and Devices*, or in the Mac's *File* menu.

Originals come out as they went in, with their Live Photo video and RAW file. An edited photo gets a second file, such as `IMG_1 edited.jpg`. The tags, people, caption, date and place are in an `.xmp` file next to each photo, which most photo apps read; a favorite has five stars there. *Export Everything* sorts the photos into folders by year and month and writes a text file for each album with the paths of its photos. It leaves out Recently Deleted, and nothing it writes is encrypted. No file in the folder is ever replaced.

## What's missing

- Uploading while the app is closed. An iPhone sends large files only while it's open.
- Freeing up space on a device whose photos are all in iCloud.
- Importing a library from Apple's Photos app.
