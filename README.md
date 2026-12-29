# ZeroBlocker

Free, open source Safari content blocker for macOS, iOS, and visionOS. No
subscriptions, accounts, or ads. Built on
[blood-safari-extension](https://github.com/chandrakumarreddy/blood-safari-extension).

## Status

Early scaffold. The app, five content blockers, and web extension build, and the
content blockers load in Safari on iOS. Each content blocker has only a test rule,
so **ZeroBlocker does not block real ads or trackers yet**. The rule compiler and
filter list downloads come next.

There are no prebuilt downloads yet. Build from source.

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
- [Privacy](docs/PRIVACY.md)

## Check that blocking works

    python3 -m http.server 8765 --bind 127.0.0.1 --directory tests/fixtures

Open `http://localhost:8765/` in Safari with all five content blockers on. Every
script except `control` should show as blocked.

## License

MIT. See [LICENSE](LICENSE).
