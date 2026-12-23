# Contributing

LocalGallery is a SwiftUI app for iPhone, iPad and Mac in `App/`, on the Swift package in `Kit/`. [App/README.md](App/README.md) explains how to run it.

## Test

`make help` lists the commands. On a Mac with Xcode 26 or newer, this installs XcodeGen and writes the project, tests the package, tests the app on the Mac and in an iPhone simulator, and takes pictures of it, which go into `App/build/screenshots`. You need the first line only once.

```sh
make bootstrap
make test
make test-app
make screenshots
```

On Linux, `make test` tests the package. `Kit/tools/test-linux.sh` lists what it needs at the top.

GitHub tests the package on every push. It tests the app on `main`, and on a pull request with the label `ci:mac`, and attaches the screenshots to the run. The commands and workflows are shared with other apps through [apple-ci](https://github.com/j23n/apple-ci).

## Write

- Docs and comments describe what the code does now. Don't add plans or roadmaps.
- Don't put a comment behind a command that people paste. The Mac's shell, zsh, hands its words to the command as arguments.
- When the app changes, check that the [website](site/README.md) is still true.

## License

Contributions are under [MPL-2.0](LICENSE). Don't add dependencies under the GPL or LGPL to the app.
