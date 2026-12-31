# What Pellicola and the People app leave for each other

People in the library can be linked to those in the People app. Each app leaves files for the other, on each device. `Kit/Sources/GalleryPeople/PeopleShare.swift` reads and writes them, and `App/Sources/PeopleApp/PeopleModel.swift` decides when. The People app describes the same format in its own repository, so a change needs both.

## Where the files are

They're in the folder `Shared` of the app group `group.com.j23n.people.pellicola`. The keys are in the Keychain group `<team>.com.j23n.people.pellicola`. Only these two apps are in the two groups. A build without a team isn't, and doesn't have the switch.

| File | Who writes it | Its key's service |
| --- | --- | --- |
| `names-1.sealed` | People | `pellicola` |
| `photos-1.sealed` | Pellicola | `people` |
| `portrait-<version>.sealed` | Pellicola | `people` |

A key is 32 random bytes with the account `key`, which stay on the device. Whoever writes a file makes its key, and the other app only reads it. A file is JSON, or a JPEG for a portrait. It's sealed with AES-GCM as CryptoKit's `combined`, with the file's name as the authenticated data. Dates are ISO 8601 in UTC. Both JSON files have a `version`, which is 1. Neither app reads another one. New fields don't change it.

**The names** have everyone in People who has a name:

```json
{"version": 1, "madeAt": "2026-12-31T11:00:00Z", "people": [
  {"id": "person:…", "joined": ["person:…"], "name": "Lena Berg", "contactNames": ["Lena Berg"]}
]}
```

`id` is the same on all devices. `joined` has the IDs of those who became part of this one. `contactNames` is what their contacts are called in the address book. `"portraits": true` next to `people` says that People wants pictures. Without it, Pellicola leaves none.

**The photos** have everyone in People who's linked to someone in the library:

```json
{"version": 1, "madeAt": "2026-12-31T11:05:00Z", "people": [
  {"id": "person:…", "photos": 128, "link": "com.j23n.localgallery.next://person?people=person:…",
   "portrait": "5f0a3c9d1b7e42688c1d0e9f3a7b2c46", "chosen": true, "source": "…"}
]}
```

Hidden people and people without photos aren't in it. A photo of two people in the library who are the same one in People counts once. `portrait` is the version of their picture. `chosen` is true when someone chose that picture in Pellicola, and missing when the app picked it. `source` is Pellicola's own note of which photo it's from, as a code that says nothing without the key. People ignores it.

**A portrait** is a square JPEG of a face with some room around it: upright, in sRGB, without metadata, at most 512 pixels wide and never enlarged. Its version is the first half of the JPEG's SHA-256, as 32 lowercase hex digits, so a file never changes.

It's the picture that Pellicola shows for the person, as edited. When no face is marked on that one, it's the newest photo with one. Hidden and deleted photos, and faces that only the app named, are never used. When several people in the library are the same one in People, a chosen picture goes first, then the one of whoever has the most photos.

## When they come and go

- Pellicola's switch is off at first. Until it's on, the app reads nothing and leaves nothing.
- Pellicola writes its file at each launch and when a link or a number changes. It reads the names again when it comes to the front, and when it syncs.
- New portraits come first, then the photos that name them. Then those that aren't named anymore are deleted, or all of them when People doesn't want any.
- When a picture can't be made right now, such as before its photo has reached the device, the last one stays if its photo may still be used.
- When the switch is turned off, or the names aren't there anymore, Pellicola deletes its files and its key. A file that's there but can't be read doesn't count as gone, because before the first unlock nothing can be read.

## The link

The library keeps the `id` that someone was linked with, as the person's `peopleID` ([LIBRARY.md](LIBRARY.md)). It isn't changed when People joins two people. Pellicola looks for it in `id` and `joined` each time, so taking them apart again gives each their own photos back. An ID that isn't in the names stays too: that person may not have reached this device yet.

- `com.j23n.localgallery.next://person?people=<id>` opens the photos of whoever is linked. When several are, the app asks who's meant. When nobody is, it shows all people.
- `com.j23n.people://person?id=<id>` opens someone in People.
