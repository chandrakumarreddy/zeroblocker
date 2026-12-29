# Signing

Create `Xcode/Config/Local.xcconfig`, which git ignores:

    DEVELOPMENT_TEAM = ABCDE12345
    APP_BUNDLE_ID = com.example.zeroblocker

Use your own team ID and a bundle ID that nobody else has registered. The app, its
six extensions, and the App Group all take their identifiers from these two values.

| | Free Apple ID | Paid Apple Developer account |
|---|---|---|
| App works for | 7 days | Up to 1 year |
| Renew by | Running it from Xcode again | Running it from Xcode again |

ZeroBlocker registers seven app IDs. A free Apple ID can register only ten in seven
days, so avoid changing the bundle ID often.

## Releases

`.github/workflows/release.yml` signs, notarizes, and publishes the macOS app when a
`v*` tag that matches `VERSION` is pushed. It has not been run yet. It needs a
Developer ID Application certificate and these repository secrets:

- `APPLE_TEAM_ID`
- `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`
- `NOTARY_KEY_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`
