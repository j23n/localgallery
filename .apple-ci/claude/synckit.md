# j23n apps on SyncKit: shared rules

These rules hold in j23n's apps that keep their data in [SyncKit](https://github.com/j23n/synckit): caniretireyet, localgallery, localmusic and people. They come from j23n/apple-ci (`claude/synckit.md`), and each of those apps keeps a copy in `.apple-ci/claude/`. Don't edit the copy: change apple-ci, then refresh it with `make update-apple-ci`, or with `claude/update.sh synckit` in an app without apple-ci's Makefile rules. Where the app's own CLAUDE.md disagrees with this file, the app's file wins. SyncKit's README says how an app uses it, and its docs/FORMAT.md what goes into the store.

## The pin

- **Pin SyncKit to a commit, and keep every app on the same one.** Move the pin in all of them together. Its format isn't final: read its README before moving the pin.
- automerge-swift stays at the exact version SyncKit pins. Never call `forkAt`.

## Data

- **Only one module reads and edits Automerge documents,** or one file in an app without modules. Screens get that module's own types, never a document.
- **Give a natural key to what two devices can make on their own:** a file its hash or its path, a link what it links. Everything else gets a random name. Only an entity with a random name is erased after it's deleted.
- **Keep a collection as a map by ID,** not a list, and change only the entries that changed. Then edits on two devices merge.
- **A container that two devices could both create comes from a `Genesis`,** unless the app flattens its keys instead. A test pins a `Genesis`'s hash. Never change one.
- **Never change what a field means, or the `SyncApp`'s ID.** Add a field instead. Other devices run other versions of the app.
- **Document what the app puts into SyncKit** in `docs/`: the entities, how conflicts are settled, and what the app asks the person.

## Syncing

- **After `sync()`,** work the app's own tables or files out again for `report.changed`, then call `handled(_:)`. Read `unhandledChanges()` when the app starts and after a sync that threw.
- **An app with blobs sends them apart from edits,** with `uploadBlobs()`.
- **Do what every row of "What an app shows" says,** in SyncKit's README, and show the list of devices that it names below the table. A new field or error there gets its sentence in the app when the pin moves.
- **Only one engine opens the folder.** A widget or an extension reads what the app wrote for it into the App Group.
- **Show the recovery code before anything syncs,** and call `start(savedCode:)` only once the person says that they saved it.
- SyncKit's folder isn't in the device's backups. An app that keeps its data only there says that it's the only copy until sync is on, and offers sync or an export.

## Keys and stores

- **Use SyncKit's `KeychainSecretStore` and `CoordinatedFolderAccess`,** not copies of them. Keep the `service` name the app's keys are already under, so they are found. Pass `fallsBackToLoginKeychain: true` when the app has a Mac build without a provisioning profile that must work, and then in every build of the app (SyncKit's README, "The Keychain").
- A `SecretStore` returns `nil` only when a secret isn't there, and throws while the Keychain is locked. Otherwise the device gives up its place in the vault.
- A `FolderAccess` throws when it can't reach the folder. It never returns an empty list then.
- The app's acknowledgments show the licenses of SQLCipher (BSD), Automerge (MIT) and Swift Crypto (Apache 2.0).
