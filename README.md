# ZeroBlocker

Free, open source Safari content blocker for macOS, iOS, and visionOS. No
subscriptions, accounts, or ads. Built on
[blood-safari-extension](https://github.com/chandrakumarreddy/blood-safari-extension).

## Status

In development. An unsigned [preview for Apple silicon Macs](https://github.com/chandrakumarreddy/zeroblocker/releases/tag/preview-0.1.0-2)
is ready to download. For iPhone, iPad, and Apple Vision Pro, build from source.

- The app downloads filter lists from their publishers, compiles them into Safari
  rules on your device, and loads them into six content blockers.
- The rule compiler is written in Swift. The compiler in the Blood package is still a
  stub, so Blood supplies only the engine version for now.
- The content blockers and the web extension's popup work in Safari in the iOS 18.5
  simulator. Page scripts have automated tests but have not been checked in Safari yet.
- iCloud sync, macOS updates, and the iOS in-app filter need a signed build and have
  not been tested in one.

[Filter sources](docs/SOURCES.md) explains which lists are used and what they miss.

## Build

Needs an Apple silicon Mac with macOS 15 or later, Xcode, Blood 0.0.25, and
XcodeGen (`brew install xcodegen`).

    git clone https://github.com/chandrakumarreddy/zeroblocker.git
    cd zeroblocker
    make bootstrap
    make mac
    open build/ZeroBlocker.app

`make bootstrap` generates `swift/SafariCore` and `Xcode/ZeroBlocker.xcodeproj`.
Run it again after changing the Blood dependency. `make wasm` builds
`build/SafariScripts.wasm`.

- [Install on macOS](docs/INSTALL-macOS.md)
- [Install on iOS](docs/INSTALL-iOS.md)
- [Install on visionOS](docs/INSTALL-visionOS.md)
- [Signing](docs/SIGNING.md)
- [Releasing](docs/RELEASING.md)
- [In-app filter](docs/IN-APP-FILTER.md)
- [Privacy](docs/PRIVACY.md)

## Check that blocking works

    python3 -m http.server 8765 --bind 127.0.0.1 --directory tests/fixtures

Open `http://localhost:8765/` in Safari with all six content blockers on. Every
script except `control` should show as blocked.

## License

MIT. See [LICENSE](LICENSE). Filter lists are not included in this repository and keep
their own licenses, which [NOTICE](NOTICE) lists.
