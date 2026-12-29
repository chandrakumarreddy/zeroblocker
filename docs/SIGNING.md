# Signing

Create `Xcode/Config/Local.xcconfig`, which git ignores:

    DEVELOPMENT_TEAM = ABCDE12345
    APP_BUNDLE_ID = com.example.zeroblocker

Use your own team ID and a bundle ID that nobody else has registered. The app, its
seven extensions, and the App Group all take their identifiers from these two values.

## Free and paid accounts

| | Free Apple ID | Paid Apple Developer account |
|---|---|---|
| App works for | 7 days | Up to 1 year |
| Renew by | Running it from Xcode again | Running it from Xcode again |
| App IDs | 10, each expiring after 7 days | No such limit |
| Devices | 3 | 100 of each type a year |
| Apps on each device | 3 | No such limit |
| Safari extensions | Yes | Yes |
| App Groups | Check Apple's table | Yes |
| Network extension (in-app filter) | No | Yes |
| iCloud (settings sync) | No | Yes |
| Developer ID and notarization | No | Yes |

ZeroBlocker registers eight app IDs, so a free Apple ID has room for only two more.
Avoid changing the bundle ID.

The app and its extensions share settings and rules through an App Group. If your
account can't sign one, the blockers on iPhone and iPad use only the few test rules built
into the app. A Mac build without a team doesn't need one: it uses
`~/Library/Application Support/<bundle ID>` instead. The
[in-app filter](IN-APP-FILTER.md) is not part of the default project or of releases,
because a free account can't sign it.

Apple's current limits:

- [Compare memberships](https://developer.apple.com/support/compare-memberships/)
- [Supported capabilities](https://developer.apple.com/help/account/reference/supported-capabilities-ios)

## Releases

Release signing uses two unrelated keys:

- **Developer ID Application**, issued by Apple, signs the macOS app and disk image so
  that macOS opens them.
- **Sparkle's EdDSA key**, which you generate yourself, signs each update so that
  installed copies accept it.

See [Releasing](RELEASING.md) for how to create and store both.
