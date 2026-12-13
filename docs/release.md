# Release runbook

## TestFlight

Pushing a tag such as `v1.2.0` on a commit on `main` uploads a signed
iOS build, version 1.2.0, to App Store Connect
([ADR 0006](adr/0006-testflight.md)). Apple Silicon Macs install the
same build from TestFlight. `.github/workflows/testflight.yml` calls
j23n/apple-ci's shared workflow, which runs `make testflight` on a
`macos-26` runner: it builds the Rust core, stages no model pack (so
tagging and faces are off), archives with automatic signing and uploads.
The build number is `git rev-list --count HEAD`, as for every build.

- **Check signing first:** Actions › TestFlight › Run workflow, without
  "Upload". It archives, signs and exports, and prints the entitlements.
- **Once, on your Mac:** create the app in App Store Connect
  (`com.j23n.localgallery.app`) and archive it once from Xcode so the
  App IDs of the app and widget, the App Group and the iCloud key-value
  store are registered.
- **Once per repository** (Settings › Secrets and variables › Actions):
  `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (an Admin
  Team API key's `.p8`).
- Only the repository owner can start the job, and only from `main`.
- **Locally:** `make testflight` with `TEAM`, `ASC_KEY_ID`,
  `ASC_ISSUER_ID` and `ASC_KEY_PATH` set; `EXPORT_DESTINATION=export`
  keeps the signed build in `.build/Exports`. It stages only a
  tagging-only pack (`PACK_VARIANT=tagging`), never the face models.

See j23n/apple-ci's README, "TestFlight", for the details.

## Unsigned validation

`.github/workflows/build.yml` also runs on tags: it archives unsigned
and checks the `.app` layout, and never publishes anything itself.

## Operator checklist (local)

```bash
git checkout <tag>
./scripts/build_core.sh --release
# Optional pack — required only if you want tagging/faces in that build:
cd scripts/build_model_pack
# …create venv, build_pack.py --no-faces for anything you will give away
cd ../..
PACK_VARIANT=tagging ./scripts/prepare_pack.sh
xcodegen
# Any available iPhone simulator (iOS 18+). Helper: scripts/pick_ios_simulator.sh
xcodebuild test -project LocalGallery.xcodeproj -scheme LocalGallery \
  -destination "platform=iOS Simulator,name=$(./scripts/pick_ios_simulator.sh)" \
  -testLanguage en -testRegion US
cd core && cargo test --workspace
cd ../linux && cargo test --no-default-features
```

A tagging-only pack is the distribution default: the full pack's face
models are research / non-commercial. Personal builds may stage
`PACK_VARIANT=full`.

## Linux

```bash
cd linux
cargo test --no-default-features
cargo build --release --features ml    # only if a pack will be installed
```

Do not upload the binary as a "release artifact" from tag CI. Package
locally (see [linux/INSTALL.md](../linux/INSTALL.md)).

## Pack and license

- App: [MPL-2.0](../LICENSE) ([ADR 0004](adr/0004-mpl-licensing.md)).
- Model weights: separate. Do not ship `buffalo_sc` faces.
- HEIC: ImageIO on iOS analysis; software path elsewhere. No libheif.

## Taxonomy provenance (manual gate)

`scripts/build_model_pack/taxonomy.lock.json` pins the derived
Objects/Scenes path list (`taxonomy_paths.txt` and
`taxonomy_paths_sha256`). CI requires that path/hash check.

The declared source repository
`https://github.com/j23n/photo-tools` is currently not publicly
fetchable (private or 404). Until a verified commit whose mapping
reproduces `taxonomy_paths_sha256` can be supplied,
`lock_taxonomy.py --check` reports unresolved provenance as a warning
(exit 2) and CI does not fail on that step. Do not invent a source
commit.
