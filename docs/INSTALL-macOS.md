# Install on macOS

There is no signed download or Homebrew cask yet. Build from source on an Apple
silicon Mac with macOS 15 or later. Intel Macs are not supported, because the rule
engine builds only for arm64.

1. Install Xcode, Blood 0.0.25, and XcodeGen (`brew install xcodegen`).
2. Build the app:

       git clone https://github.com/chandrakumarreddy/zeroblocker.git
       cd zeroblocker
       make bootstrap
       make mac

3. Move `build/ZeroBlocker.app` to `/Applications` and open it.
4. In Safari, open Settings > Extensions and turn on the ZeroBlocker extensions.

Without a signing team the build is ad-hoc signed, and Safari hides its extensions.
To show them, turn on "Show features for web developers" in Safari's Advanced
settings, then "Allow unsigned extensions" in Developer settings. Safari resets
that choice when it quits. To avoid this, [sign with your own team](SIGNING.md).

To update, run `git pull`, then repeat steps 2 and 3.
