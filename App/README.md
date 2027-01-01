# The app

One app for iPhone, iPad and Mac. Its library is in the app, encrypted, and syncs between your devices with [SyncKit](https://github.com/j23n/synckit). `Sources/` has the screens, and `../Kit` has everything below them.

A library starts on one device and stays there until you turn on sync, which goes through your iCloud, or through a folder or a Nextcloud account that you choose. For iCloud and Nextcloud, the app has to be signed with your team. Without a team it syncs through a folder only. The sync screens are SyncKit's own, the same in all apps that use it.

**Only use copies of photos.** The format can still change, and nobody outside has reviewed SyncKit. The keys of the test libraries are in a file next to them.

## Try it without iCloud

To try sync on one Mac, the devices can meet in a folder instead, `/Users/Shared/LocalGallery Test`. `App/tools/run.sh` starts the app with that folder, on the Mac and in a simulator. You need Xcode 26 or newer with an iOS simulator. In the repository's folder, run the app on this Mac, and in an iPhone simulator as a second device:

```sh
App/tools/run.sh mac
App/tools/run.sh iphone
```

The script can do more:

| Command | What it does |
| --- | --- |
| `App/tools/run.sh ipad` | Runs the app in an iPad simulator, as another device |
| `App/tools/run.sh mac Second` | Runs it once more on this Mac, as another device |
| `App/tools/run.sh reset` | Deletes all of these libraries with every photo in them, after it asked |

1. **Start a library.** On the Mac, choose *Get Started*. Then import some photos, or drag files or a folder into the window.
2. **Turn on sync.** Choose *Turn On Sync* on the card in *Collections*, or in *Pellicola > Settings > Sync*. The app shows a recovery code. Confirm that you saved it. The rest happens in the background, and *Activity* shows how far it is.
3. **Add the second device.** On the Mac, choose *Add a Device* on the *Sync* page. On the second device, choose *Join Another Device* and type the code from the Mac. Check that both show the same number, and approve it on both. Then the photos appear.
4. **Make a conflict.** Open *Settings* on both and turn off *Connected to the other devices*. Edit the same photo on both, such as a crop on one and black and white on the other. Turn the switch on again on both. The question appears on both, and one answer settles it everywhere.

A change goes out after a few seconds. The other device looks for it once a minute, when you come back to the app, and when you choose *Sync Now*.

To stop, choose *Turn Off Sync* at the end of the *Sync* page. That device first fetches the files that it doesn't have and keeps its photos. It syncs again after you join it to another device, or with the recovery code when it was the only one.

Other conflicts to try: a different date or caption on each device, a photo deleted on one and edited on the other, an album deleted on one and renamed on the other, or a photo erased from *Recently Deleted* on one and restored on the other.

## Import from Apple Photos

Needs a Mac with macOS 27, and Xcode 27 to build it. Choose *Import from Apple Photos* in the *File* menu, in *Settings*, or where the library is still empty. It opens in the *Activity* window. The import only reads the Photos library of this Mac.

1. **Look first** counts what's there and says what comes over. Nothing is copied yet.
2. **Try one album** copies one album. Look at it in Pellicola before you go on.
3. **Copy** brings everything, the newest photos first: originals with their RAW files and Live Photo videos, finished edits, dates, places, captions, keywords, ratings, favorites, hidden photos, bursts, albums and folders. You can pause or quit at any time, and it resumes where it left off.
4. **Check** reads every file back and compares the albums. *Catch Up* brings what's new or changed in Photos since.

Good to know:

- What you change or delete in Pellicola stays that way. *Copy* and *Check* say where the two libraries differ.
- An edit comes as a finished picture beside the original, because only Photos can read its steps. People and titles aren't in Apple's API either.
- Photos leaves out hidden photos while its Hidden album is locked. Turn the lock off in Photos' settings first.
- A photo keeps the time zone that Photos knows, from macOS 27.3 on. Otherwise the one in the file counts.
- The copy takes as much room again as the originals. The import stops while 10 GB are left.

`App/tools/run.sh mac main -library sample-new -import look` tries it with drawn photos instead of your own.

## New photos from the iPhone's camera

The Camera app always saves to Apple Photos. Pellicola can copy new photos from there by itself, on an iPhone or iPad. Choose *Copy New Photos* on the card in *Collections*, or turn it on in *Settings*, and allow access to all photos.

- **When:** as soon as you open Pellicola, for some seconds after you leave it, and in the background when the system gives it time. Nobody can say when that is, and it does nothing after you swipe the app away in the app switcher.
- **What:** everything that's added to Apple Photos, also screenshots and photos from other apps, with what the import from Apple Photos brings. Captions, keywords and ratings need iOS 27. *Added since* in *Settings* starts at the day you turned it on. An earlier day brings older photos.
- **Later changes:** a new edit, date or favorite in Apple Photos comes along the next time. What you changed in Pellicola stays.
- **No photo twice:** one that's in the library already, such as from the import on your Mac, is found by its original. What you deleted in Pellicola doesn't come back.

*Offer to delete copied photos* is off at first. Turned on, Pellicola offers to delete those photos in Apple Photos that it copied and whose files have all gone up with sync. While you sync through a folder it offers none, because the folder may be on this device only. Before that, it reads each copy back and compares the original with the one in Apple Photos. Then the system asks you. If you use iCloud Photos, they go from Apple Photos on all your devices, and stay in its *Recently Deleted* album for up to 30 days. Test sync with a second device before you use it.

A simulator has photos to try this with, but no background time. `-library sample -show collections -newPhotos YES` uses drawn ones.

## Try it with iCloud

You need a paid Apple developer account, and two devices that are signed in to the same iCloud account.

1. **Name your team,** once per Mac. Add the line `export J23N_TEAM=` with your team's ID to the file `~/.zshrc`, and open a new Terminal window. The ID is under *Membership details* on [developer.apple.com/account](https://developer.apple.com/account).
2. **Run it on the Mac.** Run `xcodegen` in the repository's folder, open `LocalGallery.xcodeproj` and run the app on *My Mac*. `xcodegen` writes your team into `Signing.xcconfig` when that file is missing. Git ignores it. The first time, Xcode registers the app and its iCloud container, `iCloud.com.j23n.localgallery`.
3. **Run it on the iPhone.** Connect it, choose it in Xcode and run the app there too.
4. **Start a library** on the Mac, turn on sync and add the iPhone, as in the test without iCloud. The iPhone can scan the code.

Then see that:

- A favorite on one device shows on the other within a few seconds while both are open, or within a minute if the push is lost.
- Two edits of one photo, made with both devices in airplane mode, become a question on both.
- An original that's only in iCloud comes to the iPhone when you zoom into the photo, and the photo gets sharper.
- After you delete the app's data in the iPhone's iCloud settings, both devices ask before they upload it again.

An app from Xcode uses the container's development environment. Apps from TestFlight and the App Store use the production environment, which is empty at first, and they never see each other's data. Before the first TestFlight build, it needs the schema:

1. Sync once with the app from Xcode, with a photo larger than 200 KB in the library.
2. Choose *Deploy Schema Changes* in the [CloudKit Console](https://icloud.developer.apple.com).

`run.sh` ignores the team, so its test libraries never get to iCloud.

## Sync through a folder or Nextcloud

*Use Another Place* on the *Sync* page has the library sync through another place than iCloud. The app makes a folder called *LocalGallery Sync* there, and everything in it is encrypted. Don't rename it: your devices find it by this name.

- **A folder** that you pick, such as one in iCloud Drive or on a server. Pellicola deletes originals here to make room only where the folder says that it has uploaded them. Only iCloud Drive and services like it do.
- **Nextcloud,** with your server's address, which needs HTTPS. You sign in on the server's own page. The app gets a password of its own there, which opens all of your files. A build without a team doesn't offer Nextcloud, because it couldn't protect that password.

Both devices have to use the same place. No push comes from either, so a device looks for changes once a minute while the app is open. To move to another place, turn sync off and set it up again.

Neither has been tried on a real iPhone or iPad yet.

## Look at one photo

Click or tap a photo to open it. Swipe sideways or use the arrow keys for the photos next to it. Pinch or double-tap to zoom, and then drag to look around.

On an iPhone or iPad, swipe up or down to go back to the screen you came from. The photo follows your finger, and goes back to its place when you let go early. While it's zoomed, a swipe moves the photo instead.

On a Mac, press Esc to go back. While you name faces, the first press ends that. In the caption, it ends typing.

## Do something with a photo

Right-click a photo in a grid on the Mac, or hold it on an iPhone or iPad. The menu has what the bar for picked photos offers: make it a favorite, add it to an album or take it out, change its place, hide, share or delete it, and on the Mac export it. In *Recently Deleted*, it puts the photo back or erases it.

## Live Photos

A photo with *LIVE* at the top left moves. Press and hold it on an iPhone or iPad, or force click it on a Mac with a Force Touch trackpad. It goes back to the photo when you let go. A click on *LIVE* plays it once, also with a mouse. The speaker next to it turns the sound off for all Live Photos.

- **The video** is fetched when you play it the first time, if it isn't on this device. That needs a connection.
- **Edits:** a photo that you edit in Pellicola doesn't move, because the video doesn't have the edit. *Show Original* brings it back. One that was edited in Apple Photos plays with that edit.

`App/tools/run.sh mac main -library sample -open photo:snow` opens a drawn one, and `-play YES` plays it.

## Edits

*Done* saves an edit as a new version, and *Cancel* drops it. When you choose something else in the sidebar during an edit, the app asks whether to save your changes first. On the Mac, it also asks when you close the window or quit.

`App/tools/run.sh mac main -library sample -open photo:lake -edit YES` opens the editor.

## What the app works on

While photos come in, or the app looks for faces and tags, a bar floats low over the photos. It says how far that is. For several things, it shows the percentage of the one that has the most left to do. An import doesn't wait for faces and tags: the app looks at its photos meanwhile, the newest first, and goes on after the import. The bar leaves out photos whose pictures aren't on this device yet, and goes away while the device is hot or saves power. A photo that's open shows without it. The upload after you turn on sync is in the bar too, until fewer than 20 files are left. While it doesn't work, the bar leaves it out, and *Activity* says why.

*Activity* shows all of it, also while nothing happens: the imports, sync while it's on, and for faces and tags how many photos were looked at and what was found. Click the bar to open it. On the Mac, it's also in the *Window* menu, and on an iPhone or iPad in the settings. *Sync Settings* there opens the *Sync* page.

- **Resume:** when faces or tags haven't gone through every photo, it says why. They go on by themselves once the device has cooled down or no longer saves power. *Resume* has them go on right away, unless the device is too hot, and tries again where a look failed. An import from Apple Photos that stopped, also because the app was closed, goes on with *Resume* too. It looks at Apple Photos first, then copies what's missing.
- **Reset:** *Reset Faces* and *Reset Tags* have the app look at every photo again, on all your devices. *Keep what I did* only forgets what the app found itself. *Delete everything* also removes your people and the names you gave, or the tags you added. That can't be undone.

`App/tools/run.sh mac main -library sample-looking` shows the bar with made-up numbers, and `-library sample-uploading` does for an upload.

## Uploads and space

An iPhone or iPad goes on with an upload after you leave the app: for some seconds to send your last change, after an import until it's done, for some seconds now and then, and at times while it charges and you don't use it. The system shows the upload after an import and lets you stop it. It can end any of these early; then the upload goes on later where it stopped. If you swipe the app away in the app switcher, it uploads nothing until you open it again. A Mac uploads while the app is running, also without a window, and doesn't go to sleep by itself meanwhile.

*Upload on cellular data* in *Settings > Sync* is on at first, and each device has its own. While it's off, new photos and videos wait as long as the device is on cellular data or a personal hotspot, and an upload that runs stops. It goes on by itself on another connection, while the app is running. Changes such as albums, favorites and tags still go out, so other devices know of a new photo before they have its picture. Downloads go on too. In Low Data Mode, files wait too, also on Wi-Fi and whatever the switch says. The system can turn it on by itself for a personal hotspot. When the library syncs through a folder, the files don't reach that folder while they wait, but what's there already goes up as the folder's own app decides.

Thumbnails are on every device. Whether all originals are too is a switch in *Settings > Sync*. A Mac keeps them all at first. While it's off and sync is on, the button below it deletes the originals here that have gone up with sync. When less than 5 GB are free, the app does that by itself, for the oldest photos first, and after the originals the larger previews. An original comes back when you zoom into the photo, edit, share or export it, or play a video or a Live Photo. If you turn the switch off on all your devices, the only copy of an original may be the one where the library syncs.

## Work on it

Run `xcodegen` in the repository's folder and open `LocalGallery.xcodeproj`. Run it again after a pull, and after you add or remove a file. The launch arguments are in `Sources/Library/Libraries.swift` and `Launch.swift`; `-library sample` opens drawn sample photos.

## Widgets

The *Photos* widget shows a photo that changes every hour, on the home screen, on the Mac's desktop and in Notification Center. Edit the widget to choose all photos, favorites, an album, a person or a tag. A click opens the photo in the app. If you're in the middle of an edit there, the photo waits until you choose *Done* or *Cancel*.

The *Memories* widget shows four of the day's memories, one for each quarter of the day. A click opens the memory. It has memories for a week without the app.

A widget that's new, or shows something else now, gets its photos when the app is open.

The widgets can't open the library. The app leaves these for them, outside of it:

- the names of all albums and tags, and of the people who aren't hidden, to choose from.
- for what a widget on this device shows, up to 24 smaller copies of photos, with their dates. They change every day the app runs. Copies that no widget needs are deleted.
- while there's a *Memories* widget, the titles and dates of the memories of the next seven days, and one smaller photo for each.

Hidden and deleted photos, and photos of people you hid, are never among them. These files are encrypted with a key of their own, which is in the Keychain and never leaves the device. In a build without a team, the key is in a file next to them, in `/Users/Shared/LocalGallery Test`.

The system keeps the finished pictures of the widgets itself, and the name of what each one shows. The app can't encrypt those. On an iPhone or iPad that's locked, the widgets hide their photos.

With a team, the app, its widgets and its extension for the Files app share the app group `group.com.j23n.localgallery.next` and a Keychain group. Xcode registers them the first time.

## Photos in the Files app

On an iPhone or iPad, *Show photos in the Files app* in *Settings* is off at first. Turned on, Pellicola is a place in the Files app, and in every app that lets you choose a file. A picker that shows Apple Photos can't show other galleries. A Mac doesn't have the switch.

There are two folders: *Recents* with the 100 newest photos and videos, and *Favorites* with the 100 newest favorites. Each file is what other apps get when you share the photo: the original, or a JPEG with your edit. Nothing you do in the Files app changes the library.

- **Left out:** hidden and deleted photos, photos of people you hid, files over 250 MB, and originals that aren't on this device.
- **Room:** the files are copies, because the Files app can't open the library. Together they take at most 1 GB, and less when under 6 GB are free.
- **When:** Pellicola updates them while it's open, for some seconds after you leave it, and when it works in the background.
- **Encryption:** the copies that the app leaves are encrypted with a key of their own, like those for the widgets. The system knows the files' names and dates, and its search finds the names. Files that you open are copied by the system, and the app can't encrypt those.
- **Turned off,** all of these copies are deleted, also the system's.

If Pellicola isn't in the list in the Files app, choose *Edit* in the menu of its *Browse* tab and turn it on there.

The extension is `App/Files`, and `Kit/Sources/GalleryFiles` does its work. It gets some 20 MB of memory from the system, so it opens files in parts.

## Albums and folders

An album holds photos, and a folder holds albums and other folders. The sidebar shows them as a tree on the Mac and iPad, and so does *Show All* next to *Albums* in *Collections*, also on an iPhone:

- **Look at a folder:** choose it, and you see the photos of all albums in it, also of those in folders inside. The newest are first, and each photo is there once. The arrow next to a folder opens it in the tree.
- **Move:** on the Mac and iPad, drag an album or a folder between two others, or onto a folder to put it inside. Hold it over a closed folder, and the folder opens. *Move To* in the menu does the same, also on an iPhone.
- **Rename:** choose *Rename* in the menu. Right-click for it on the Mac, or hold the album on an iPhone or iPad.
- **Remove a folder:** choose *Remove Folder, Keep Albums*, and what's in it moves to where the folder was. *Delete Folder and Albums* deletes the albums too. The photos stay in the library either way.

Which folders are open is up to each device. Another import from Apple Photos leaves the names and places that you changed here.

## People

A photo's details show who is on it. Click *+* beside *People* to add someone, whether or not their face shows. Click a face there to see that person's photos, make this photo their picture, or take their name off. *Name Faces* in the photo's menu shows the marked faces: click one to name it, change the name or say who it isn't. To mark another, drag a box around it or click it. Then the person's picture in *People* shows that face.

The app can find faces itself. It asks once, in *People*, and a switch in *Settings* changes the answer. Then it looks at each photo once while the app is open, also during an import, and puts faces that look alike together. *People* asks who they are. From then on it names that person on other photos too: such a name has a question mark in *Name Faces*. In the details, it's lighter and has a small sparkle, and a click on it lets you say yes or no. A person's page has a button to check them all. A no stays, and the app doesn't name that face the same way again.

To fix wrong photos on a person's page, choose *Fix Wrong Photos* in its menu, pick them and choose *Not Lena*, or whoever it is. That takes the name off, or puts somebody else's in its place. *Choose Picture* in the same menu sets the photo that stands for the person. Both are also in the menu of each photo there: hold it, or right-click on the Mac.

When the app asks about many faces at once, a click takes one out or puts it back. To see the whole photo, point at a face and click the button in its corner, or hold the face on an iPhone or iPad. The arrow keys go on to the next one.

Everything happens on your devices, with two small models in `../Kit/Sources/GalleryFaces`. What a face looks like is kept as 128 numbers, which sync encrypted. The device also keeps a small picture of each face it showed or will ask about, so that long lists scroll well. Those are encrypted too, in a folder next to the library, and don't sync. When you turn finding off or erase a photo, its numbers are deleted on all devices. The names that the app gives aren't stored; each device works them out. `Kit/Sources/GalleryLibrary/FaceSorter.swift` has the limits for when two faces count as one person.

### Contacts

Where you type a name, the app can suggest people from this device's address book. Choose *Suggest Names from Contacts* there or in *Settings*, and the system asks whether Pellicola may see your contacts. On an iPhone or iPad you can allow only some of them. Choose a contact, and the new person gets their name and is linked to them.

*Link to Contact* in a person's menu links someone who is in the library already. They keep their name, and are found by the contact's name too. The same menu shows the contact's card and removes the link.

The app changes nothing in your contacts. The library keeps only the name and the ID of a contact that you linked, which sync encrypted. A contact has another ID on each device, so your other devices find it by its name. They show no card when the contact got a new name since, or when two contacts have that name. Then link it again.

### The People app

*Link people to the People app* in *Settings* is off at first. Turn it on, and turn on sharing with Pellicola in the People app too. It works next to your contacts, and each device has its own switch.

Where you type a name, the app then also suggests people from there. *Link to the People App* in a person's menu links someone who is in the library already. The same menu opens their page in People and removes the link. The links sync, so you make each only once.

People gets the number of photos of everyone who's linked, and a link that opens them here. It gets no whole photos, and nothing about people who are hidden or not linked. Both apps encrypt what they leave for each other. When you turn the switch off, Pellicola deletes what it left, and the links stay in the library. [`docs/PEOPLE.md`](../docs/PEOPLE.md) describes the files.

People has an option for pictures, which is off at first. While it's on, People also gets a small picture of the face of everyone who's linked: the one that Pellicola shows for them, or a newer photo's when no face is marked on that one. Hidden and deleted photos are never used, and neither are faces that only the app named. *Settings* here says whether pictures are shared.

This needs a build with your team, the same one for both apps. Xcode registers their app group `group.com.j23n.people.pellicola` the first time.

## Tags

The app finds tags such as *Animals › Dog* or *Places › Historic › Aqueduct*. Two models look at each photo on your device: [SigLIP 2](https://github.com/google-research/big_vision/blob/main/big_vision/configs/proj/image_text/README_siglip2.md), which is part of the app, and the image classifier that's part of the system. Nothing leaves the device for them. A photo is looked at once, usually on the device that imports it, and the tags sync. An import doesn't wait for that. Photos that nobody has looked at get their tags while the app is open. The settings show how many are left, for tags and for faces. In a photo's details, found tags are lighter than your own and have a small sparkle. Click one to keep it or remove it. A removed one doesn't come back.

A photo gets a tag only when the app is fairly sure, so some photos get none. *Clouds*, *Blue Sky*, *Grass* and *Tree* show only on photos where it found nothing else.

What the models saw is kept as 768 numbers and a few words for each photo, which sync encrypted. They're deleted on all devices when you erase the photo.

`Kit/Sources/GalleryTags/Tags/tags.txt` lists the tags. [Its README](../Kit/Sources/GalleryTags/README.md) says how to change it. A switch in *Settings* turns finding off for the whole library and hides what it found.

## Search

On the Mac and iPad, the search field is in the toolbar, and ⌘F puts the cursor there. An iPhone has a *Search* tab. The search covers the whole library, wherever you start it. Text finds file names, captions, tags, people and places. Below the field, three filters narrow it down:

- **People:** everyone you choose has to be on the photo.
- **Tags:** the photo needs every tag you choose. *Nature* also finds *Nature › Lake*.
- **Dates:** a year, a month, or from one day to another. The day counts where the photo was taken. A photo without a date counts from when it was added.

The lists show only what's on the photos found so far. While you type, buttons above the photos offer the people, tags and months that the text may mean. A click makes one a filter. The cross next to the filters ends the search and shows the screen you came from.

## Sort photos

The *Sort* button above the photos sorts them by the date they were taken, the date they were added, file size or name, each in both directions. An album has its own order too. The arrow keys and swipes go through the photos in the same order.

Every album and person keeps an order of its own. Other pages share one with those of the same kind, such as all tags. *Photos* shows months only when it's sorted by the date taken. A photo without a date counts from when it was added. What you choose stays on this device, and a memory's slideshow always goes from the oldest photo to the newest.

## Similar photos

When you take several photos of the same thing in a row, *Similar Photos* puts them into a group. Open one to keep the best and delete the rest:

- **Look:** swipe, use the arrow keys or click the small photos below. Every photo shows in the same place and stays zoomed, so you can compare details.
- **Pick:** choose *Keep* on each photo you want, or press the space bar. Favorites are picked already. Without a pick, the button at the bottom is *Delete All*, which asks first.
- **Finish:** *Keep 3, Delete 47* moves the others to *Recently Deleted*, where they stay for 30 days, and opens the next group. *Keep All* and *Delete All* are in the menu too. Esc goes back to the list, and nothing changes.

The *Sort* button puts the newest or the oldest groups first, or those with the most or the fewest photos. The next group follows that order.

A group you're done with doesn't come back, on any of your devices, unless another photo joins it.

The app compares the 768 numbers that it keeps for each photo's tags, so photos it hasn't looked at yet are in no group. A photo joins a group when it looks like the others and was taken at most two minutes after the last of them. The frames of a burst from Apple Photos always belong together, also those that the grid leaves out. A frame you keep shows in the grid. Videos, hidden photos and photos without a date are in no group. Each device works the groups out itself. `Kit/Sources/GalleryLibrary/SimilarPhotos.swift` has the limits.

## Places

*Places* in *Collections*, and in the sidebar on the Mac and iPad, sorts the photos by town and country. A photo belongs to its nearest town, up to 50 km away. The small map at the top opens the large one, which fills an iPhone's screen. On the Mac and iPad, it's next to the sidebar. Photos close together share a pin with their number, and come apart as you zoom in. A click on a pin opens its photos.

The app draws the small map itself, from outlines of all countries made from [Natural Earth](https://www.naturalearthdata.com) data (`Kit/tools/world.py`). When not all photos fit on it, it shows where most of them are. The large map comes from Apple, which learns the area. So it loads only when you open it.

### Missing places

*Missing Places* under *Utilities* has the photos that don't say where they were taken, such as those of a camera without GPS. Screenshots and other PNG, GIF and WebP files aren't in it.

- **Nothing gets a place before you confirm it.** *To Check* has the photos with a suggestion, *Unknown* those without one, and *Placed* those that got one from you.
- **A suggestion** comes from photos with a place that were taken around then, from an album's name or from the files' names. It's nearly certain when another photo with a place was taken within an hour, or when one before and one after on the same day are from the same spot.
- **A town in a name counts** when there are other photos from there. A town without any has to be the whole name, apart from numbers, and not a very small one.
- **The photos are in groups.** A group ends when a day passes without a photo, or when the next day was somewhere else. *Confirm* gives each photo of a group the place next to it. On the Mac, the arrow keys go through the list and Return confirms.
- **Confirm All** takes all suggestions, or only the nearly certain ones. *Undo* takes back what you confirmed last.
- **A group's page** has its days, and a day opens into parts, by time and place. The marks pick a day, a part or single photos for another place, or to confirm only those. On the Mac, a click with Shift picks all up to there. On an iPhone or iPad, *Pick Up to Here* is in a photo's menu. Esc clears them, and then goes back.
- **The timeline** there shows when the photos were taken, below the photos that say where you were. When the camera's clock was off, pick a photo of each that show the same moment, or move the clock in steps of 15 minutes. The places follow. *Confirm* can correct the photos' times too.

A photo's details, its menu in a grid, and *Select* on the Mac and iPad change the place too. The app works all of it out on the device. `Kit/Sources/GalleryPlaces/MissingPlaces.swift` and `NameHints.swift` have the limits and what they were measured with. `-library sample-missing -open missing` shows it with sample photos.

### Place names

A photo's place shows the nearest town, and a search finds photos by town and country. A larger town is found by its names in other languages too, such as Köln by *Cologne*. The names come from a list of 170,000 towns in the app, made from [GeoNames](https://www.geonames.org) data (`Kit/tools/towns.py`), so no place leaves the device for them. A map does need Apple's map service, which learns the area but gets no photos. That's why the app shows one only after a click on *Map* or *Show on Map*, or on *Show on a Map* in a photo's details.

## Memories

*Collections* shows up to ten memories each day: the photos of this day in earlier years, trips, days at home with many photos, and albums. *Show All* has every trip, busy day and album. A memory opens with its photos, and *Play* shows them one after the other.

- **A trip** is a time away from home. Home is wherever there are photos from many days over half a year or longer, so nobody has to set it.
- **An album** with mostly the same photos gives a trip its name. Otherwise the towns and countries do.
- **Not in memories:** hidden photos, photos without a date, and photos of people you hid.
- **Hide a memory** in its menu, and it's hidden on all your devices. *Show All* can bring it back.

Each device works them out from the same library. So every device shows the same ones, and no photo or place leaves it for them. A test library with few photos has memories too, from four photos on. `-library sample -today 2027-10-10` shows those of another day.

## Get your files out

- **A few photos:** the *Select* button, a checkmark in a circle, then the export button. On the Mac, Esc cancels the selection. On an iPhone or iPad it opens the share sheet, which hands them to another app or saves them to Files. On the Mac, *Share* hands them to another app, and *Export to a Folder* copies them. *Share* first fetches originals that aren't on this device. A bar says how far that is, and can stop it.
- **One photo:** *Share* in its menu, and on the Mac also *Export to a Folder*.
- **An album or a folder of albums:** *Export* in its menu.
- **The whole library:** *Export Everything* in *Settings*, or in the Mac's *File* menu.

Originals come out as they went in, with their Live Photo video and RAW file. An edited photo gets a second file, such as `IMG_1 edited.jpg`. The tags, people, caption, date and place are in an `.xmp` file next to each photo, which most photo apps read; a favorite has five stars there. *Export Everything* sorts the photos into folders by year and month and writes a text file for each album with the paths of its photos. It leaves out Recently Deleted, and nothing it writes is encrypted. No file in the folder is ever replaced.

## What's missing

- Looking for tags and faces while the app is closed.
