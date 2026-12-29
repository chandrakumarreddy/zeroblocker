#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 2 ] || [ ! -d "$1/Contents" ]; then
  echo "usage: check-signing.sh APP_PATH TEAM_ID" >&2
  exit 2
fi

APP="${1%/}"
TEAM="$2"
GROUP="$TEAM.$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
EXTENSIONS=7
FAILED=0
BINARIES=0

report() {
  echo "$1: $2" >&2
  FAILED=1
}

while IFS= read -r -d '' file; do
  [[ "$(file -b "$file")" == *Mach-O* ]] || continue
  BINARIES=$((BINARIES + 1))
  name="${file#"$APP"/}"
  details="$(codesign -dvv "$file" 2>&1 || true)"
  entitlements="$(codesign -d --entitlements - --xml "$file" 2> /dev/null || true)"
  grep -q '^Authority=Developer ID Application: ' <<< "$details" || report "$name" "not signed with Developer ID"
  grep -qx "TeamIdentifier=$TEAM" <<< "$details" || report "$name" "not signed by team $TEAM"
  grep -Eq '^CodeDirectory .*flags=[^ ]*runtime' <<< "$details" || report "$name" "no hardened runtime"
  grep -q '^Timestamp=' <<< "$details" || report "$name" "no secure timestamp"
  ! grep -q 'com.apple.security.get-task-allow' <<< "$entitlements" || report "$name" "allows debugging"
  case "$name" in
    Contents/MacOS/* | Contents/PlugIns/*)
      grep -Fq 'com.apple.security.app-sandbox' <<< "$entitlements" || report "$name" "no sandbox"
      groups="$(plutil -extract 'com\.apple\.security\.application-groups' xml1 -o - - <<< "$entitlements" 2> /dev/null || true)"
      grep -Fq "<string>$GROUP</string>" <<< "$groups" || report "$name" "no App Group $GROUP"
      ! grep -Fq 'temporary-exception.files' <<< "$entitlements" || report "$name" "has a file access exception"
      ;;
  esac
done < <(find "$APP" -type f -print0)

[ "$BINARIES" -gt 0 ] || report "$APP" "no Mach-O binaries found"
found="$(find "$APP/Contents" -path '*/PlugIns/*.appex' -prune -print | wc -l | tr -d ' ')"
[ "$found" -eq "$EXTENSIONS" ] || report "$APP" "has $found extensions instead of $EXTENSIONS"
exit "$FAILED"
