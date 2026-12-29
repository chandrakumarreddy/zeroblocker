# Filter sources

ZeroBlocker ships no third-party lists. The app downloads them over HTTPS from their publishers, keeps the last good copy on the device, and checks each one again after 24 hours. Requests carry no cookies and no identifiers. Every URL and licence is in [NOTICE](../NOTICE).

## Safari

Safari extensions share a budget of 50,000 rules each, so a list that mostly repeats another one is left out.

| Subcategory | Lists | Notes |
| --- | --- | --- |
| `ads-generic` | AdGuard Base (Safari build), uBlock filters | AdGuard Base already contains EasyList. uBlock filters mainly add scriptlets. |
| `ads-video` | uBlock quick fixes | Video sites, YouTube included. |
| `ads-popups` | None | Covered by the pop-up rules inside the `ads-generic` lists. |
| `ads-regional` | IndianList and 19 other regional lists | On by default. Download only the lists for the languages and country of the device. IndianList covers Hindi and 11 other languages of India and South Asia. |
| `trackers` | EasyPrivacy, DuckDuckGo Tracker Radar, Disconnect | |
| `cname-cloaked` | AdGuard CNAME-cloaked ads | EasyPrivacy already contains its own CNAME files. The full AdGuard CNAME tracker list is over 9 MB and does not fit. |
| `analytics` | Five sections of AdGuard Tracking Protection | The complete list is 3.6 MB, largely first-party host names, and is expected to exceed one extension. |
| `social-widgets` | AdGuard Social Media | |
| `fingerprinting` | uBlock privacy | Includes scriptlets. |
| `cryptominers` | NoCoin | |
| `regional-trackers` | RU AdList Counters | Russian sites. |
| `first-party` | None | EasyPrivacy and the AdGuard sections include first-party rules. |
| `annoyances-cookies` | AdGuard Cookie Notices | |
| `annoyances-overlays` | AdGuard Popups | |
| `annoyances-app-banners` | AdGuard Mobile App Banners | |
| `annoyances-chat` | EasyList Chat Widgets | |
| `annoyances-newsletters` | EasyList Newsletter Notices | |
| `annoyances-notifications` | EasyList Notifications | |
| `annoyances` | AdGuard Other Annoyances | |
| `adult` | OISD NSFW Small | About 18,000 of the most visited adult sites. Larger lists exceed 50,000 rules. |
| `adult` | tiuxo porn hosts | 369 hosts. |

## In-app filter (iOS)

| List | Notes |
| --- | --- |
| DuckDuckGo Tracker Radar | Default. |
| AdGuard DNS filter | |
| HaGeZi Multi PRO mini | About 122,000 entries. |
| OISD small | About 71,000 entries. |

## Failed downloads

A list is rejected when the server does not use HTTPS, answers with an error, sends a web page, or sends a body that is nearly empty or over 16 MB. The previous copy stays in use and the error is recorded for the app to show.
