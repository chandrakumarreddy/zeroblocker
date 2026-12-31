<p align="center">
  <img src="website/icon.svg" width="128" height="128" alt="ZeroBlocker logo: a white shield on a blue square">
</p>

<h1 align="center">ZeroBlocker</h1>

<p align="center">
  A free, open source ad and tracker blocker for Safari on Mac, iPhone, iPad and Apple Vision Pro.<br>
  No subscriptions, no accounts, no ads, and no feature held back.
</p>

<p align="center">
  <a href="https://zeroblocker.vercel.app">Website</a> ·
  <a href="https://github.com/chandrakumarreddy/zeroblocker/releases/tag/preview-0.1.0-3">Download the Mac preview</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="docs/PRIVACY.md">Privacy</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0060d1" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-0060d1" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/iOS-17.4%2B-0060d1" alt="iOS 17.4 or later">
  <img src="https://img.shields.io/badge/visionOS-2%2B-0060d1" alt="visionOS 2 or later">
</p>

| Block or allow a site | Allow ads, block trackers | See what was blocked |
| :---: | :---: | :---: |
| <img src="website/media/popup-home.webp" width="240" alt="The Safari popup asks: Block ads on gardennotes.example? Yes is selected."> | <img src="website/media/popup-allow.webp" width="240" alt="No is selected, and Still block trackers here is on."> | <img src="website/media/popup-list.webp" width="240" alt="Blocked resources, grouped into ads, trackers and annoyances."> |

The real Safari popup, shown with example data.

> [!NOTE]
> ZeroBlocker is still in development. See [what has been tested](#project-status) before you rely on it.

## Features

### Blocking

Each category has its own switch and rule count, and everything below is on by default.

| Category | What it blocks | Filter lists |
| --- | --- | --- |
| **Ads** | Banners, video ads, pop-ups, regional ads | AdGuard Base, uBlock filters, 20 regional lists |
| **Privacy** | Trackers, analytics, social widgets, CNAME-cloaked trackers, fingerprinting scripts, cryptominers | EasyPrivacy, DuckDuckGo Tracker Radar, Disconnect, AdGuard, uBlock privacy, NoCoin |
| **Annoyances** | Cookie notices, page pop-ups, app banners, chat widgets, newsletter and notification prompts | AdGuard, EasyList |
| **Adult content** | About 18,000 of the most visited adult sites | OISD NSFW Small, tiuxo |

- **Regional lists for your languages.** Your device downloads only the lists that match its languages and country, from Hindi and 11 other South Asian languages to Arabic, Chinese, French, German, Japanese, Korean, Russian, Spanish and more.
- **Payments and CAPTCHAs keep working.** Known CAPTCHA and checkout services, such as Stripe, are never blocked, whatever the filter lists say.

The adult list can't cover every site, so don't rely on it as a parental control. [Every list and why it was chosen](docs/SOURCES.md).

### YouTube and X

- **YouTube ads.** Removes ad data before the player reads it, skips ads that still get through, and hides the ad slots around the video.
- **YouTube search filter.** Click the filter icon in YouTube's search box and describe what you want, such as "coding tutorials". Results whose transcript doesn't fit are hidden. Apple Intelligence judges the transcripts on your Mac. It is hidden until you click the icon, and a switch in the popup shows it on every search. It needs macOS 26 or later with Apple Intelligence.
- **Promoted posts on X.** Finds promoted posts in the timeline and hides them.

YouTube ads and X ads each have their own switch in the app.

### Control for each site

- **One question.** The Safari popup asks "Block ads on this site?" Answer Yes or No.
- **Support a site without being tracked.** Answer No, then keep "Still block trackers here" on.
- **Blocked resources.** See what was stopped on the page, grouped by category, with an optional count on the toolbar icon. Safari doesn't report what it blocks, so the list is approximate.

### Your own rules

- **Block a URL**, optionally only for certain resource types such as scripts, images or media.
- **Hide an element** with a CSS selector.
- **Block cookies** from a site.
- **Advanced lists.** Paste scriptlet rules written for uBlock Origin or AdGuard. A list stays off until you choose to trust it.
- **One switch** turns all custom rules on or off.

### Fingerprinting protection

Adds light noise to canvas and audio data, so sites have a harder time recognizing your device. It is on by default. If it breaks an image or audio tool, turn it off in the popup.

### Filter lists you can check

- **Daily updates.** Lists are checked again after 24 hours, in the background on iPhone and iPad. If a download fails, the last good copy stays in use.
- **Verify filters.** Tests the rules saved on your device and answers Proved, Violated or Not proved, with an example.
- **Tracker coverage.** Shows how many tracker rules are loaded in Safari and how many didn't fit its limit.

### Made for Apple devices

- **Mac:** runs in the menu bar with no Dock icon. Turn blocking on or off, update lists, or open at login.
- **iPhone and iPad:** the app is under 1 MB before filter lists.
- **Accessibility:** VoiceOver labels and layouts for large text.
- **iCloud sync:** optional, through your private iCloud database. Needs a signed build.
- **Trackers in other apps (iOS):** an optional [DNS filter that runs on the device](docs/IN-APP-FILTER.md). Needs a paid Apple Developer account and is not in the default build.

## Privacy

- No ZeroBlocker servers, accounts, analytics or tracking.
- Filter lists come straight from their publishers over HTTPS, without cookies or identifiers. A publisher can still see your IP address.
- Safari applies the blocking rules without telling ZeroBlocker which pages you visit. The separate web extension runs the popup and page fixes on your device.
- The YouTube search filter asks YouTube for transcripts, and only when you use it. Results are forgotten when Safari quits.

[Read the full privacy details](docs/PRIVACY.md).

## Install

| Device | Needs | How |
| --- | --- | --- |
| Mac | Apple silicon, macOS 15 or later | [Download the preview](https://github.com/chandrakumarreddy/zeroblocker/releases/tag/preview-0.1.0-3) or [build it](docs/INSTALL-macOS.md) |
| iPhone and iPad | iOS or iPadOS 17.4 or later | [Build it with your Apple ID](docs/INSTALL-iOS.md) |
| Apple Vision Pro | visionOS 2 or later | [Build it](docs/INSTALL-visionOS.md) |

The Mac preview is not signed or notarized by Apple, and it is older than the code here, so some features above are missing from it. To open it:

1. Move ZeroBlocker to Applications and open it. macOS will block it.
2. In System Settings > Privacy & Security, choose **Open Anyway**.
3. In Safari > Settings > Advanced, turn on **Show features for web developers**.
4. In Safari > Settings > Developer, turn on **Allow unsigned extensions**. Safari resets this each time it quits.
5. In Safari > Settings > Extensions, turn on all seven entries that start with **ZeroBlocker**.

To avoid step 4, [sign a build with your own team](docs/SIGNING.md).

## Build from source

You need an Apple silicon Mac with macOS 15 or later, Xcode, [Blood](https://github.com/chandrakumarreddy/blood-safari-extension) 0.0.25, and XcodeGen (`brew install xcodegen`).

```sh
git clone https://github.com/chandrakumarreddy/zeroblocker.git
cd zeroblocker
make bootstrap
make mac
open build/ZeroBlocker.app
```

`make bootstrap` generates `swift/SafariCore` and `Xcode/ZeroBlocker.xcodeproj`. Run it again after you change the Blood dependency. `make wasm` builds `build/SafariScripts.wasm`.

### Check YouTube playback

After you change `youtube.js`, and before you install a build, run `make check-youtube`. It opens YouTube in a web view, reloads a video, opens the next one, and fails if either is paused, muted, showing an ad or loaded twice.

### Check that blocking works

```sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory tests/fixtures
```

Open <http://localhost:8765/> in Safari with all six content blockers on. Every script except `control` should show as blocked.

## How it works

1. The app downloads filter lists from their publishers.
2. A compiler written in Swift turns them into Safari rules on your device.
3. Six content blockers load the rules: Ads, Privacy, Social, Extra, Cookie and Adult. Safari allows 50,000 rules in each.
4. A web extension adds the popup and the page fixes that rules alone can't do.

ZeroBlocker is built on [blood-safari-extension](https://github.com/chandrakumarreddy/blood-safari-extension). Blood's own rule compiler is still a stub, so for now it supplies only the engine version.

## Project status

| Part | Status |
| --- | --- |
| Content blockers and popup | Work in Safari in the iOS 18.5 simulator |
| YouTube search filter | Used in Safari on a Mac. The search box icon has automated tests only |
| YouTube ads | Automated tests. Some ads can still get through in Safari |
| X and fingerprinting protection | Automated tests only, not yet checked in Safari |
| iCloud sync, Mac app updates, iOS in-app filter | Not yet tested in a signed build |
| Vision Pro | Builds, but not tested |

## Documentation

- Install on [macOS](docs/INSTALL-macOS.md), [iOS](docs/INSTALL-iOS.md) or [visionOS](docs/INSTALL-visionOS.md)
- [Signing](docs/SIGNING.md) and [releasing](docs/RELEASING.md)
- [Filter sources](docs/SOURCES.md)
- [In-app tracker filter](docs/IN-APP-FILTER.md)
- [Privacy](docs/PRIVACY.md)

Found a problem? [Open an issue](https://github.com/chandrakumarreddy/zeroblocker/issues).

## License

[MIT](LICENSE). Filter lists are not included in this repository and keep their own licenses, which are listed in [NOTICE](NOTICE).

Safari, iPhone, iPad, Mac and Apple Vision Pro are trademarks of Apple Inc. ZeroBlocker is not affiliated with Apple, YouTube or X.
