# Install on visionOS

Build from source only. The visionOS app builds, but it has not been tested on a
device or in the Simulator.

1. Install Xcode with the visionOS platform, Blood 0.0.25, and XcodeGen
   (`brew install xcodegen`).
2. Clone the repository.
3. For a device, set your team and bundle ID as described in [Signing](SIGNING.md).
4. Run `make bootstrap`, then open `Xcode/ZeroBlocker.xcodeproj`.
5. Choose the `ZeroBlockerHost_visionOS` scheme and an Apple Vision Pro or
   simulator with visionOS 2 or later, then run it.
6. Turn on the ZeroBlocker extensions in Safari's extension settings.
