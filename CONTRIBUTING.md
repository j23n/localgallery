# Contributing

LocalGallery is a SwiftUI app for iPhone, iPad and Mac in `App/`, on the Swift package in `Kit/`. [App/README.md](App/README.md) explains how to run it.

## Test

On a Mac with Xcode 26 or newer:

```sh
swift test --package-path Kit    # the package
xcodegen                         # writes the Xcode project
App/tools/test.sh mac            # the app on this Mac
App/tools/test.sh iphone         # the app in an iPhone simulator; needs jq
```

On Linux, `Kit/tools/test-linux.sh` tests the package. It lists what it needs at the top.

A pull request that changes the app, `Kit/` or `scripts/` runs the Mac's tests on GitHub and takes screenshots, which are attached to the run.

## Write

- Docs and comments describe what the code does now. Don't add plans or roadmaps.
- When the app changes, check that the [website](site/README.md) is still true.

## License

Contributions are under [MPL-2.0](LICENSE). Don't add dependencies under the GPL or LGPL to the app.
