# Changelog

## 0.1.0 (unreleased)

- App for macOS, iOS, and visionOS with categories, custom rules, and settings.
- One question for each website, "Block ads on example.com?", with Yes or No in the Safari popup and the app.
- Six content blockers: Ads, Privacy, Social, Extra, Cookie, and Adult. In Safari, each name starts with "ZeroBlocker".
- Adult websites are blocked by default, using a list of about 18,000 sites.
- Filter lists downloaded from their publishers and compiled on the device.
- Web extension with a popup, element hiding, page scripts, and fingerprinting protection that is on by default.
- Regional ad and tracker lists for the languages and country of the device are on by default.
- On the Mac, ZeroBlocker runs in the menu bar with no Dock icon.
- iCloud sync and macOS updates for signed builds.
- Optional in-app tracker filter for iOS, for builds signed with a paid account.
- "Verify filters" checks each rule group and shows Proved, Violated, or Not proved with an example.
- The Safari popup lists what was blocked on the page. The list stays on the device.
- Advanced rules: scriptlet lists that you add yourself run only after you trust them.
- VoiceOver labels and layouts for large text.
- A card for each category with its own switch and rule count, and a sidebar with a detail pane on Mac and iPad.
- CAPTCHAs and payment checkouts such as Stripe are never blocked, whatever the filter lists say.
- YouTube videos are requested without ads, so they start without the long wait, and promoted posts on X are hidden. Each has its own switch.
- Optional YouTube search filter: describe the videos you want under the search box, and results whose transcript does not fit are hidden. A button clears the description. It needs a Mac with Apple Intelligence.
- A website can show ads while its trackers stay blocked.
- A switch for all custom rules, and a switch for the number on the Safari toolbar button.
- Filter lists update in the background on iPhone and iPad.
- Smaller downloads: the iPhone app is under 1 MB and the Mac disk image is about 1.1 MB.
