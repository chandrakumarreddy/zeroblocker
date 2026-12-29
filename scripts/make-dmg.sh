#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: make-dmg.sh APP_PATH OUTPUT.dmg (--adhoc | --identity NAME)" >&2
  exit 2
}

[ $# -ge 3 ] || usage
APP="${1%/}"
OUTPUT="$2"
IDENTITY=""
case "$3" in
  --adhoc) [ $# -eq 3 ] || usage ;;
  --identity) [ $# -eq 4 ] && [ -n "$4" ] || usage; IDENTITY="$4" ;;
  *) usage ;;
esac

if [ ! -f "$APP/Contents/Info.plist" ]; then
  echo "not a macOS app: $APP" >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir "$STAGE"
ditto "$APP" "$STAGE/$(basename "$APP")"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$(dirname "$OUTPUT")"
rm -f "$OUTPUT"
if diskutil image create from --help > /dev/null 2>&1; then
  CREATE=(diskutil image create from --format ULMO --volumeName ZeroBlocker "$STAGE" "$OUTPUT")
else
  CREATE=(hdiutil create -volname ZeroBlocker -srcfolder "$STAGE" -fs HFS+ -format ULMO "$OUTPUT")
fi
if ! "${CREATE[@]}" > "$WORK/create.log" 2>&1; then
  cat "$WORK/create.log" >&2
  exit 1
fi

if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" --timestamp "$OUTPUT"
  codesign --verify --strict "$OUTPUT"
fi
hdiutil verify -quiet "$OUTPUT"
