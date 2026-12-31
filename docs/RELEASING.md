# Releasing

Pushing a tag such as `v0.1.0` runs `.github/workflows/release.yml`. **The workflow has
not been run yet.** It publishes a GitHub Release with:

| File | Contents |
|---|---|
| `ZeroBlocker-<version>.dmg` | macOS app for arm64. App and disk image are signed, notarized, and stapled |
| `ZeroBlocker-<version>.ipa` | iOS app, ad-hoc signed, no provisioning profile. Must be re-signed to install |
| `SafariScripts-<version>.wasm` | WebAssembly rule engine |
| `checksums.txt` | SHA-256 of the files above |

It then updates `appcast.xml` (Sparkle) and `altstore.json` (AltStore) on the
`gh-pages` branch. The `altstore.json` in the main branch is only the template for the
app's details. Versions are added to the published copy.

If a secret, the changelog section, or the `gh-pages` branch is missing, the workflow
fails before it builds. It never publishes an unsigned build.

## One-time setup

### 1. Developer ID certificate

This needs a paid Apple Developer account. Create a Developer ID Application
certificate in Xcode > Settings > Accounts > Manage Certificates, signed in as the
Account Holder. It goes into your login keychain, which is all that a release built on
your Mac needs.

For the GitHub workflow, also export it with its private key from Keychain Access as a
`.p12` file with a strong password.

### 2. Notarization credentials

For a release built on your Mac, create an app-specific password at
[account.apple.com](https://account.apple.com), then save it in your keychain. The
command asks for the password, so don't type it on the command line:

    xcrun notarytool store-credentials zeroblocker --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID

For the GitHub workflow, use an API key instead. In App Store Connect, open Users and Access > Integrations and create a team API key
with the Developer role. Download the `.p8` file and note the key ID and issuer ID.

### 3. Sparkle key

Sparkle doesn't use the Developer ID certificate. It has its own EdDSA key pair. After
Xcode has fetched the Sparkle package, find its tools in
`.build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin` and run:

    ./generate_keys
    ./generate_keys -x sparkle-private-key

The first command saves the private key in your login keychain and prints the public
key. Set it as `SPARKLE_PUBLIC_KEY` in `Xcode/Config/App.xcconfig` and commit it. The
second exports the private key for the repository secret.

Keep an offline backup of the private key. If you lose it, plan the replacement with
[Sparkle's key rotation steps](https://sparkle-project.org/documentation/) before you
release again.

### 4. Repository secrets

Only the GitHub workflow needs these. Add them in Settings > Secrets and variables > Actions, or with `gh secret set`:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | Ten-character team ID |
| `DEVELOPER_ID_P12_BASE64` | The `.p12` file in base64 |
| `DEVELOPER_ID_P12_PASSWORD` | Its password |
| `NOTARY_KEY_BASE64` | The `.p8` file in base64 |
| `NOTARY_KEY_ID` | API key ID |
| `NOTARY_ISSUER_ID` | API issuer ID |
| `SPARKLE_PRIVATE_KEY` | Contents of `sparkle-private-key` |

Send files through a pipe so that their contents stay out of your shell history:

    base64 -i certificate.p12 | gh secret set DEVELOPER_ID_P12_BASE64
    base64 -i notary.p8 | gh secret set NOTARY_KEY_BASE64
    gh secret set SPARKLE_PRIVATE_KEY < sparkle-private-key

Delete the exported files afterwards, and keep the backups somewhere safe.

### 5. GitHub Pages

Create a `gh-pages` branch that contains `icon.png`, the app icon that AltStore shows.
Then turn on Pages for that branch in the repository settings. The feeds will be at:

- `https://chandrakumarreddy.github.io/zeroblocker/appcast.xml`
- `https://chandrakumarreddy.github.io/zeroblocker/altstore.json`

## Make a release

1. Set the new version in `VERSION`.
2. In `CHANGELOG.md`, replace `(unreleased)` in that version's heading with the date,
   such as `## 0.1.0 (2027-01-15)`. The section becomes the release notes.
3. Test the build without an Apple account:

       ./scripts/build-release.sh --adhoc

   The files are in `build/release`. The disk image name ends in `-unsigned`. Don't
   publish it.
4. Run `make check-youtube`, then install the build and check in Safari that a YouTube
   video plays with sound after a reload and after you open the next video.
5. Merge to `main`, then tag that commit and push the tag:

       git tag v0.1.0
       git push origin v0.1.0

6. When the workflow finishes, download the disk image, open it on another Mac, and
   check that the previous version offers the update.

## Build a signed release on your Mac

After steps 1 to 3 of the setup:

    DEVELOPMENT_TEAM=YOUR_TEAM_ID NOTARY_PROFILE=zeroblocker ./scripts/build-release.sh --signed

Set `BUILD_NUMBER` too if you will publish it. An API key works in place of the profile:
set `NOTARY_KEY_PATH`, `NOTARY_KEY_ID`, and `NOTARY_ISSUER_ID`. The script stops before
building if the certificate, the credentials, or the Sparkle key is missing.

Before notarizing, `./scripts/check-signing.sh APP_PATH TEAM_ID` checks the app, its seven
extensions, and Sparkle for the Developer ID certificate, your team, the hardened runtime,
and a secure timestamp. It also checks that the app and extensions use the team's App
Group. Signed builds don't have the exception for `~/Library/Application Support` that
builds without a team need, so they start with new settings.

### Check the first notarized build in Safari

Safari 18.4 and later
[loads notarized web extensions](https://developer.apple.com/documentation/safari-release-notes/safari-18_4-release-notes)
from outside the App Store. Apple's note doesn't mention content blockers. Before you
promise either one, turn off "Allow unsigned extensions" on a Mac with Safari 18.4 or
later, install the notarized disk image, and check that Safari lists all seven extensions,
that they stay on after Safari restarts, and that ads are blocked.

## If a release fails

- **Before the GitHub Release exists:** fix the cause and rerun the workflow. If the fix
  needs a commit, delete the tag and tag the new commit.
- **After the GitHub Release exists:** choose "Re-run failed jobs", which publishes the
  feeds for the files already released. Don't rerun every job: a new build would have
  different checksums, so the workflow refuses.
- **A bad release:** publish a new version. Sparkle doesn't install an older build over
  a newer one.

The build number is the workflow's run number, which always increases. Sparkle compares
it to decide what is newer, so don't rename or replace the workflow file without
making sure that build numbers still go up.

## Homebrew

`packaging/homebrew/zeroblocker.rb` is a template for a separate tap repository named
`homebrew-<name>`. After the first release, copy it to `Casks/zeroblocker.rb` there and
set `version` and `sha256` from `checksums.txt`. The placeholder checksum is all zeros,
so the template can't install anything by mistake. Update both values for each release.

## Free build check

`./scripts/check-free-build.sh APP_PATH` fails if the app links StoreKit, uses its
purchase APIs, or contains purchase wording. `build-release.sh` runs it on both apps.
