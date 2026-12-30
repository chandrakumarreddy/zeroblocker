# Privacy

ZeroBlocker has no accounts, analytics, ads, or tracking, and there are no
ZeroBlocker servers. Safari applies the content blocker rules without telling
ZeroBlocker which pages you visit.

## Network requests

- **Filter lists.** The app downloads lists directly from their publishers and checks
  them again after 24 hours. Requests carry no cookies or identifiers, but a publisher
  can see your IP address, as with any download. [NOTICE](../NOTICE) lists every URL.
- **YouTube search filter.** Off by default. When you turn it on, the extension asks
  YouTube for the transcript of each video in your search results. YouTube can see
  those requests, as it can see the search itself.
- **macOS updates.** Release builds check for updates on GitHub Pages, which can see
  your IP address.
- **iCloud sync.** In builds signed for iCloud, sync stores your settings and custom
  rules in your own private iCloud database.

## On your device

- The web extension runs on the pages you visit so that it can block and hide items.
  It sends nothing about them off your device.
- The YouTube search filter judges transcripts with Apple Intelligence on your device.
  Your description stays on the device. Whether each video fits is remembered only
  until you quit Safari, and never for private tabs.
- The page scripts log in Settings is stored only on your device.
- The optional [in-app filter](IN-APP-FILTER.md) for iOS checks DNS lookups on your
  device. It is not part of the default build.
