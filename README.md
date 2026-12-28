# blood-safari-app

Safari content blocker and web extension for macOS and iOS, built on
[blood-safari-extension](https://github.com/chandrakumarreddy/blood-safari-extension).

## Build

Needs Blood 0.0.25, Xcode, and XcodeGen (`brew install xcodegen`).

    ./scripts/build-core.sh
    cd app && xcodegen generate && open BloodSafari.xcodeproj

`build-core.sh` builds Blood's `blood-swift` tool once, then generates
`swift/SafariCore`. Run it again after changing the Blood dependency.

## Signing

Set the bundle ID in `app/Config/App.xcconfig`. Put your team in
`app/Config/Local.xcconfig`, which git ignores:

    DEVELOPMENT_TEAM = ABCDE12345

Pushing a `v*` tag signs, notarizes, and publishes the macOS app. It needs these
repository secrets:

- `APPLE_TEAM_ID`
- `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`
- `NOTARY_KEY_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`

## Status

The Blood rule compiler is not implemented yet, so the content blocker logs an
error and uses the bundled `blockerList.json`. `filters.txt` is its future input.
The iOS app has no icon and no App Store upload.
