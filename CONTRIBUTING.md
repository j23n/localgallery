# Contributing

LocalGallery is a SwiftUI app for iPhone, iPad and Mac in `App/`, on the Swift package in `Kit/`. [App/README.md](App/README.md) explains how to run it.

## Test

On a Mac with Xcode 26 or newer, this tests the package, writes the Xcode project, and tests the app on the Mac and in an iPhone simulator. The last one needs `jq`.

```sh
swift test --package-path Kit
xcodegen
App/tools/test.sh mac
App/tools/test.sh iphone
```

On Linux, `Kit/tools/test-linux.sh` tests the package. It lists what it needs at the top.

A pull request that changes the app, `Kit/` or `scripts/` runs the Mac's tests on GitHub and takes screenshots, which are attached to the run.

## Write

- Docs and comments describe what the code does now. Don't add plans or roadmaps.
- Don't put a comment behind a command that people paste. The Mac's shell, zsh, hands its words to the command as arguments.
- When the app changes, check that the [website](site/README.md) is still true.

## License

Contributions are under [MPL-2.0](LICENSE). Don't add dependencies under the GPL or LGPL to the app.
