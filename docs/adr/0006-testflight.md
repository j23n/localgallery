# ADR 0006: TestFlight builds through j23n/apple-ci

- Status: Accepted
- Date: 2026-12-13
- Supersedes: [ADR 0003](0003-validation-only-release.md), decisions 1 and 2

## Context

The owner wants to run LocalGallery on an iPhone and a Mac from
TestFlight, the same way the other j23n apps ship (caniretireyet and
others), through the shared reusable workflow in j23n/apple-ci. ADR
0003 said a tag is only a validation pin and must not publish an
installable build.

## Decision

1. **A `v*` tag on a commit on `main` uploads a signed build to
   App Store Connect** through `.github/workflows/testflight.yml`, which
   calls `j23n/apple-ci/.github/workflows/testflight.yml` and runs
   `make testflight`. Only the repository owner can start it; it signs
   with the owner's team and App Store Connect API key from Actions
   secrets. A run by hand archives and signs without uploading unless
   "Upload" is ticked.
2. **One platform, `ios`.** Apple Silicon Macs install the same build
   from TestFlight as an iPad app. A native Mac target is a separate
   decision.
3. **No face models in a distributed build** (ADR 0003, decisions 3 and
   4, still stand). `make archive` / `make testflight` stage only a
   tagging-only pack (`PACK_VARIANT=tagging`), or none; CI has none, so
   TestFlight builds from CI ship with tagging and faces off.
4. **`Makefile` + `.apple-ci/apple.mk` exist for this flow.** Day-to-day
   build and test commands and `test.yml` are unchanged.
5. `build.yml` keeps its unsigned archive validation on tags; it still
   never publishes anything itself.

## Consequences

- The owner registers the app (bundle id `com.j23n.localgallery.app`,
  the widget extension, the App Group) in App Store Connect once, and
  sets the Actions secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`,
  `ASC_ISSUER_ID` and `ASC_KEY_P8` (apple-ci README, "TestFlight").
- `.apple-ci/apple.mk` is a copy; refresh it with `make update-apple-ci`
  rather than editing it.
