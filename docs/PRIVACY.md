# Privacy

ZeroBlocker has no accounts, analytics, ads, or tracking, and there are no
ZeroBlocker servers. Safari applies the content blocker rules without telling
ZeroBlocker which pages you visit.

## Network requests

- **Filter lists.** The app downloads lists directly from their publishers and checks
  them again after 24 hours. Requests carry no cookies or identifiers, but a publisher
  can see your IP address, as with any download. [NOTICE](../NOTICE) lists every URL.
- **macOS updates.** Release builds check for updates on GitHub Pages, which can see
  your IP address.
- **iCloud sync.** In builds signed for iCloud, sync stores your settings and custom
  rules in your own private iCloud database.

## On your device

- The web extension runs on the pages you visit so that it can block and hide items.
  It sends nothing about them off your device.
- The page scripts log in Settings is stored only on your device.
- The optional [in-app filter](IN-APP-FILTER.md) for iOS checks DNS lookups on your
  device. It is not part of the default build.
