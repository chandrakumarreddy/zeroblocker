# Install on iOS

iOS installs only apps signed for your device, so you need a Mac with Xcode and an
Apple ID. There is no prebuilt `.ipa` or AltStore source yet. ZeroBlocker needs
iOS 17.4 or later.

1. Install Xcode, Blood 0.0.25, and XcodeGen (`brew install xcodegen`).
2. Clone the repository.
3. Set your team and bundle ID as described in [Signing](SIGNING.md).
4. Run `make bootstrap`, then open `Xcode/ZeroBlocker.xcodeproj`.
5. Connect your device, choose the `ZeroBlockerHost_iOS` scheme, and run it.
6. On the device, open Settings > Apps > Safari > Extensions and turn on the
   ZeroBlocker extensions. Before iOS 18, Safari is directly under Settings.

With a free Apple ID the app stops opening after 7 days. Run it from Xcode again
to renew it. With a paid Apple Developer account it lasts up to a year.

## Simulator

Choose an iPhone simulator in step 5. No team is needed, so skip step 3.
