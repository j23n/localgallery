# What the library puts into SyncKit

The library is a [SyncKit](https://github.com/j23n/synckit) vault with the app ID `com.j23n.localgallery`. SyncKit encrypts and merges everything in it. `Kit/Sources/GalleryLibrary/Documents.swift` and `Entries.swift` read and write what this page describes.

## Entities

| Kind | One for each | Its name |
| --- | --- | --- |
| `photo` | Photo or video | Made from the SHA-256 of the original, so the same file imported on two devices is one photo |
| `album` | Album or folder | Random. One from another app has a name made from its ID there |
| `person` | Person with a name | Random |
| `prints` | Look at one photo's faces | Random, so it can be erased for good |
| `clues` | Look at what's on one photo | Random, for the same reason |
| `library` | The whole library | `library:main` |

**A photo** has its file's name, type, size and hash, when it was added, and what the person can change: `taken`, `place`, `caption`, `favorite`, `hidden`, `edit` (the version that shows), and the maps `tags`, `faces`, `people` and `edits`. `chosen` says that the person chose from the photo and similar ones, so the app doesn't ask again. `placeMark` says that `place` is the person's (`me`), or that they took it away (`no`). `foundPlace` is the place that the app copied from photos taken at nearly the same time. It counts only while there's no `place` and no `placeMark`, and it never counts as a change by the person. `tagged` and `faced` say which version of the app's models looked at it. An entry in `edits` never changes. It has the edit's steps, or says that there's a finished picture, and what the edit started from. `trashed` says that the photo is in Recently Deleted, and `restored` that it was taken out again.

**An album** has a `name`, a `kind`, a `parent` folder, an `order` among its neighbors, a `cover`, and the map `photos` from each photo's ID to its place in the album. Neighbors sort by `order` as text, so a move writes only what was moved, and another neighbor when there's no text between two of them. When a folder is removed, the albums in it move to where it was. One that another device put there meanwhile goes to the top.

**A person** has a `name`, a `cover`, and whether they're `hidden` or `featured`. `merged` names the person that this one became part of. `contact` says who they are in the address book, with the contact's name and its ID on the device that linked it. Other devices go by the name. `peopleID` is their ID in the People app, which is the same on all devices ([PEOPLE.md](PEOPLE.md)).

**Prints** hold numbers that say what the faces on one photo look like. They're erased with the photo, and all of them when finding people is turned off.

**Clues** say what the app's models saw on one photo: the words of the system's classifier, and 768 numbers from SigLIP 2. The app works the tags out from them, so a better list of tags needs no other look at the photo. It also compares the numbers to find similar photos, which each device does itself. The photo's `clues` names them. They're erased with the photo.

**The library** has the people that the person keeps apart (`apart`), the hidden memories, and whether the app finds tags and faces (`findsTags`, `faceRound`).

**A reset** gives the library a new `tagRound` or `faceRound`. What the app found in an earlier round doesn't show anymore, and every device that can looks at the photos again. A photo's `tagRound` says which round its tags are from. A full reset also removes what the person said: every entry in the photos' `tags`, or in their `faces` and `people`, and every person.

The maps come from a `Genesis` for each kind, so two devices that make the same document start from the same maps.

## Files

They're blobs of the photo:

| Blob | What it is | Where it is |
| --- | --- | --- |
| `original`, `raw`, `live` | The original, its RAW file and its Live Photo video | Where the library syncs, and on devices that keep all originals |
| `thumb`, `preview` | Two smaller pictures of the original | On every device |
| `thumb.<edit>`, `preview.<edit>` | The same for an edited version | On every device |
| `render.<edit>`, `live.<edit>` | A finished picture from another app, and its video | Like an original |

A device deletes a file to make room only when SyncKit says that the store has all of it.

Small pictures of faces aren't blobs and don't sync. Each device cuts them out of the previews and keeps them in a folder next to its library, sealed with a key of its own (`SealedShelf`).

What the app works out from the documents, its `Catalog`, is in a database next to the library (`CatalogIndex`). SQLCipher encrypts it, with a key made from the one of that folder. The app starts from it and reads only the documents that changed since. In memory it has only what the screens show and a few numbers for each photo, and asks the database for the rest. The database is no truth of its own: when it's missing or damaged, the app reads all documents again and makes a new one. After an update of the app it shows what the database holds and reads all documents in the background.

Even that takes a while in a large library. So a file, `KeptState`, has what the screens showed when the person left the app, sealed with the same key as the pictures of faces. The app opens with it (`OpeningLibrary`), and the library loads behind that. Until then, the screens may be a little old, and a change waits.

## When two devices changed the same thing

Most changes go together: tags, faces, album photos and different fields all merge. *To Review* asks about the rest. It works the questions out from the documents, so every device asks the same ones, and the answer is a change that settles them everywhere.

| What happened | What shows until then | What it asks |
| --- | --- | --- |
| Two edits of one photo | One of them, the same on all devices | Which one, both as two photos, or both together where their steps allow it |
| Two dates, places or captions | One of them | Which one |
| Two names for one person | One of them | Which one |
| Two contacts, or two people in the People app, linked to one person | One of them, the same on all devices | Nothing |
| Two people with one name | Both | Whether they're the same person |
| A photo or an album deleted on one device and changed on another | It's back | Whether to keep it |
| A photo erased on one device and restored on another | It's back | Whether to keep it |

The shared sync screens can list what came back after a deletion. This app leaves that to *To Review*, where it asks about everything else too.
