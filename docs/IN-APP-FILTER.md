# In-app tracker filter (iOS)

An optional filter that blocks tracker domains in all apps on an iPhone or iPad. It has
not been tested on a device yet.

## Who can use it

The filter needs the Network Extensions capability, which Apple gives only to paid Apple
Developer accounts. A free Apple ID can't sign it, so it is left out of the default build.

To include it, set your team as described in [SIGNING.md](SIGNING.md), then generate the
project with:

    cd Xcode && IN_APP_FILTER=YES xcodegen generate

The filter also needs the App Group. Without it, the screen says so and shows no switch.

## How it works

The filter is a VPN configuration that stays on the device. iOS asks for permission the
first time you turn it on. The tunnel routes only two addresses, which are its own IPv4
and IPv6 DNS server. No other traffic passes through it.

- A name on your list gets the answer `0.0.0.0` or `::`, with a lifetime of 5 seconds.
- A listed domain also covers its subdomains, including with hosts-format lists.
- Any other name goes to the DNS server that your current network provides.

ZeroBlocker runs no server and never picks a DNS provider for you. If it can't find your
network's DNS server, lookups fail until the network changes or you turn the filter off.

Lookups that pass are sent as ordinary, unencrypted DNS. If you use an encrypted DNS
profile, the filter may replace it while it is on.

## Limits

- Apple advises against using a packet tunnel to filter DNS
  ([TN3120](https://developer.apple.com/documentation/technotes/tn3120-expected-use-cases-for-network-extension-packet-tunnel-providers)).
  An iOS update could break it. The DNS proxy and content filter types made for this work
  need a supervised or managed device
  ([TN3134](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)).
- iOS runs one VPN of this kind at a time, so it can't be combined with another VPN app.
- Apps that use their own encrypted DNS, or connect to fixed IP addresses, are not filtered.
- Trackers that share a domain with an app's own content are not blocked.
- When you change networks, the filter turns off briefly to read the new DNS server.
  Lookups in that moment are not filtered.
- Developers report that iOS 27 can retry a blocked lookup over cellular, outside the tunnel.

There is no HTTP proxy mode. It would cover only apps that respect the proxy setting, and
Apple also advises against running a proxy inside a tunnel.

## Activity

"Trackers in Apps" counts blocked lookups by tracker domain. iOS doesn't tell the filter
which app made a lookup, so counts by app are not possible. Counts stay on the device,
hold at most 200 domains, and can be cleared.

## Pausing for one app

Blocking can't be paused for one app only, but Shortcuts can pause it while that app is open:

1. In Shortcuts, tap Automation and add one for App, with Is Opened selected.
2. Add "Pause In-App Tracking" and set the minutes.
3. Add a second automation with Is Closed and "Resume In-App Tracking".

Every app is unfiltered during the pause. Blocking resumes when the time is up, even if
the second automation doesn't run.
