# Install on visionOS

Build from source only. Releases don't include a visionOS app. It builds, but it has
not been tested on a device or in the Simulator.

You need an Apple silicon Mac with macOS 15 or later, Xcode (27 is used in
development) with the visionOS platform, Blood 0.0.25, and XcodeGen
(`brew install xcodegen`).

1. Clone the repository:

       git clone https://github.com/chandrakumarreddy/zeroblocker.git
       cd zeroblocker

2. For a device, set your team and bundle ID as described in [Signing](SIGNING.md).
   The Simulator needs no team.
3. Run `make bootstrap`, then open `Xcode/ZeroBlocker.xcodeproj`.
4. Choose the `ZeroBlockerHost_visionOS` scheme and an Apple Vision Pro or simulator
   with visionOS 2 or later, then run it.
5. Turn on the ZeroBlocker extensions in Safari's extension settings.

With a free Apple ID the app stops opening after 7 days. Run it from Xcode again to
renew it.
