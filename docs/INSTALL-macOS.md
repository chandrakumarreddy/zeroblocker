# Install on macOS

ZeroBlocker needs an Apple silicon Mac with macOS 15 or later. There is no Intel or
universal build, because the Blood static library doesn't support macOS on x64.

**No release has been published yet, so build from source for now.**

## Build from source

You need Xcode (27 is used in development), Blood 0.0.25, and XcodeGen
(`brew install xcodegen`).

1. Build the app:

       git clone https://github.com/chandrakumarreddy/zeroblocker.git
       cd zeroblocker
       make bootstrap
       make mac

2. Move `build/ZeroBlocker.app` to `/Applications` and open it.
3. In Safari, open Settings > Extensions and turn on all seven entries that
   start with "ZeroBlocker":
   - ZeroBlocker (web extension)
   - ZeroBlocker Ads
   - ZeroBlocker Privacy (trackers and cryptominers)
   - ZeroBlocker Social (analytics, social widgets and fingerprinting)
   - ZeroBlocker Extra (more tracker rules)
   - ZeroBlocker Cookie (cookie notices and other annoyances)
   - ZeroBlocker Adult (adult sites)

ZeroBlocker runs in the menu bar and has no Dock icon. Click the shield at the top of
the screen to turn blocking on or off, update the lists, open the window, or quit.
Opening the app again also shows the window. "Open at login" is in its settings and is
off by default.

Without a signing team the build is ad-hoc signed, and Safari hides its extensions.
To show them, turn on "Show features for web developers" in Safari's Advanced
settings, then "Allow unsigned extensions" in Developer settings. Safari resets
that choice when it quits. To avoid this, [sign with your own team](SIGNING.md).

To update, run `git pull`, then repeat these steps.

## Disk image

Each release will include `ZeroBlocker-<version>.dmg` on the
[releases page](https://github.com/chandrakumarreddy/zeroblocker/releases), signed
with a Developer ID and notarized by Apple.

1. Download the `.dmg` and `checksums.txt` to the same folder and check the download:

       shasum -a 256 --check --ignore-missing checksums.txt

2. Open the disk image and drag ZeroBlocker to Applications.
3. Open it, then turn on the extensions in Safari > Settings > Extensions.

A file ending in `-unsigned.dmg` is not signed with a Developer ID or notarized. Only
[previews](https://github.com/chandrakumarreddy/zeroblocker/releases/tag/preview-0.1.0-2) include one, and macOS and
Safari need the extra steps listed there to run it.

## Homebrew

There is no Homebrew tap yet. `packaging/homebrew/zeroblocker.rb` is a template for
one and can't install anything until a release exists.
