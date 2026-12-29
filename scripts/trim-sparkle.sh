#!/usr/bin/env bash
set -euo pipefail

FRAMEWORK="${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:-}/Sparkle.framework"
if [ "$CONFIGURATION" != Release ] || [ "$PLATFORM_NAME" != macosx ] || [ ! -d "$FRAMEWORK" ]; then
  exit 0
fi

VERSION="$FRAMEWORK/Versions/B"
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
[ -n "$IDENTITY" ] || IDENTITY=-
TIMESTAMP=--timestamp
[ "$IDENTITY" != - ] || TIMESTAMP=--timestamp=none

rm -rf "${VERSION:?}/XPCServices/Downloader.xpc"
find "${VERSION:?}" -name '*.lproj' ! -name 'Base.lproj' ! -name 'en.lproj' -prune -exec rm -rf {} +

for ITEM in XPCServices/Installer.xpc/Contents/MacOS/Installer Updater.app/Contents/MacOS/Updater Autoupdate Sparkle; do
  if [ "$ARCHS" = arm64 ] && [ "$(lipo -archs "$VERSION/$ITEM")" != arm64 ]; then
    lipo "$VERSION/$ITEM" -thin arm64 -output "$VERSION/$ITEM"
  fi
  strip -x "$VERSION/$ITEM" 2> /dev/null
done

for ITEM in XPCServices/Installer.xpc Updater.app Autoupdate ""; do
  codesign --force --sign "$IDENTITY" --options runtime "$TIMESTAMP" --preserve-metadata=identifier,entitlements "$VERSION/$ITEM" 2> /dev/null
done
