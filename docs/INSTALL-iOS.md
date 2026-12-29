# Install on iOS

ZeroBlocker needs iOS 17.4 or later. It isn't on the App Store, and iOS opens only
apps signed for your device, so every path below ends with a signature from an Apple
account.

**No release has been published yet, so only paths A and B work today.**

| | Path | Needs | Lasts |
|---|---|---|---|
| A | Build with a free Apple ID | Mac with Xcode | 7 days |
| B | Build with a paid account | Mac with Xcode, Apple Developer Program | Up to 1 year |
| C | Re-sign the `.ipa` | AltStore, SideStore, or Sideloadly | 7 days with a free Apple ID |
| D | TestFlight | Someone with a paid account to run it | 90 days per build |

After installing, open Settings > Apps > Safari > Extensions and turn on
all seven entries that start with "ZeroBlocker". Before iOS 18, Safari is directly under Settings.

- ZeroBlocker (web extension)
- ZeroBlocker Ads
- ZeroBlocker Privacy (trackers and cryptominers)
- ZeroBlocker Social (analytics, social widgets and fingerprinting)
- ZeroBlocker Extra (more tracker rules)
- ZeroBlocker Cookie (cookie notices and other annoyances)
- ZeroBlocker Adult (adult sites)

## A. Build with a free Apple ID

You need an Apple silicon Mac with macOS 15 or later, Xcode (27 is used in
development), Blood 0.0.25, and XcodeGen (`brew install xcodegen`).

1. Clone the repository:

       git clone https://github.com/chandrakumarreddy/zeroblocker.git
       cd zeroblocker

2. Set your team and bundle ID as described in [Signing](SIGNING.md).
3. Run `make bootstrap`, then open `Xcode/ZeroBlocker.xcodeproj`.
4. Connect your device, choose the `ZeroBlockerHost_iOS` scheme, and run it.
5. If iOS asks, turn on Developer Mode and trust your certificate in
   Settings > General > VPN & Device Management.

The app stops opening after 7 days. Run it from Xcode again to renew it. Apple also
limits a free account to 3 devices, 3 apps per device, and 10 app IDs at a time.
ZeroBlocker uses 8 of those app IDs. See
[what a free account can't sign](SIGNING.md#free-and-paid-accounts).

To try it without a device, choose an iPhone simulator in step 4. That needs no team.

## B. Build with a paid account

Follow path A with your paid team. The app works until its provisioning profile
expires, up to a year.

## C. Re-sign the .ipa

Each release will include `ZeroBlocker-<version>.ipa`. **You can't install it
directly.** It is ad-hoc signed and has no provisioning profile, so a tool must sign it
again with your own Apple ID:

- [AltStore](https://altstore.io) or [SideStore](https://sidestore.io): open the
  `.ipa` in the app. Once the first release is out, you can instead add this source to
  get updates:

      https://chandrakumarreddy.github.io/zeroblocker/altstore.json

- [Sideloadly](https://sideloadly.io): open the `.ipa` on a Mac or PC with your
  device connected.

These are separate projects with their own terms, and ZeroBlocker has not been tested
with any of them. Before you try:

- Keep all the app extensions if the tool offers to remove them. They do the blocking.
- With a free Apple ID, the 7-day and 3-app limits of path A apply, and AltStore or
  SideStore counts as one of the 3 apps. It also uses app IDs, so ZeroBlocker's 8 may
  not fit next to other apps.
- Re-signing can rename the App Group that the app shares with its extensions. If that
  happens, the blockers use the rules built into the app and ignore your settings.

## D. TestFlight

There is no public TestFlight. Anyone with a paid account can upload their own build
and invite testers. Builds expire after 90 days, and Apple reviews builds for external
testers.
