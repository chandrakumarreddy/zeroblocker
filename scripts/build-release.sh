#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
export PATH="$HOME/.blood/bin:$PATH"

usage() {
  cat >&2 << 'USAGE'
usage: build-release.sh (--signed | --adhoc) [--skip-core]
       build-release.sh --notes

--signed     Developer ID signed and notarized. Needs DEVELOPMENT_TEAM, a Developer ID
             Application identity, SPARKLE_PUBLIC_KEY in Xcode/Config, and either
             NOTARY_PROFILE (a notarytool keychain profile) or NOTARY_KEY_PATH,
             NOTARY_KEY_ID, and NOTARY_ISSUER_ID.
--adhoc      No Apple account needed. The disk image name ends in -unsigned.
--skip-core  Use the SafariCore package and WebAssembly module that are already built.
--notes      Print the changelog section for VERSION and exit.

BUILD_NUMBER sets CFBundleVersion and defaults to 1.
USAGE
  exit 2
}

VERSION="$(< VERSION)"

release_notes() {
  local notes
  notes="$(awk -v version="$VERSION" '
    /^## / { inside = ($2 == version); next }
    inside { print }
  ' CHANGELOG.md | sed -e '/./,$!d')"
  if [ -z "$notes" ]; then
    echo "CHANGELOG.md has no section for $VERSION" >&2
    return 1
  fi
  printf '%s\n' "$notes"
}

MODE=""
SKIP_CORE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --signed | --adhoc | --notes) [ -z "$MODE" ] || usage; MODE="${1#--}" ;;
    --skip-core) SKIP_CORE=1 ;;
    *) usage ;;
  esac
  shift
done

if [ "$MODE" = notes ]; then
  release_notes
  exit
fi
[ -n "$MODE" ] || usage

config_value() {
  { cat Xcode/Config/App.xcconfig Xcode/Config/Local.xcconfig 2> /dev/null || true; } |
    sed -nE "s/^$1[[:space:]]*=[[:space:]]*//p" | tail -n 1
}

IDENTITY="Developer ID Application"
if [ "$MODE" = signed ]; then
  REQUIRED=(DEVELOPMENT_TEAM)
  [ -n "${NOTARY_PROFILE:-}" ] || REQUIRED+=(NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER_ID)
  for name in "${REQUIRED[@]}"; do
    if [ -z "${!name:-}" ]; then
      echo "$name is not set" >&2
      exit 1
    fi
  done
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    NOTARY_CREDENTIALS=(--keychain-profile "$NOTARY_PROFILE")
  else
    NOTARY_CREDENTIALS=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
  fi
  SPARKLE_KEY="$(config_value SPARKLE_PUBLIC_KEY)"
  if [ -z "$SPARKLE_KEY" ]; then
    echo "SPARKLE_PUBLIC_KEY is not set, so the app could never install an update" >&2
    exit 1
  fi
  IDENTITIES="$(security find-identity -v -p codesigning)"
  if ! grep -Eq "\"$IDENTITY: .*\($DEVELOPMENT_TEAM\)\"" <<< "$IDENTITIES"; then
    echo "the keychain has no valid $IDENTITY certificate for team $DEVELOPMENT_TEAM" >&2
    exit 1
  fi
fi

BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="$(sed -n 's/^APP_BUNDLE_ID = //p' Xcode/Config/App.xcconfig)"
GROUP_ID="group.$BUNDLE_ID"
DERIVED="$ROOT/.build/DerivedData"
OUT="$ROOT/build/release"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

rm -rf "$OUT"
mkdir -p "$OUT"
release_notes > "$OUT/release-notes.md"

if [ "$SKIP_CORE" -eq 0 ]; then
  ./scripts/build-core.sh
  ./scripts/build-wasm.sh
fi
cp build/SafariScripts.wasm "$OUT/SafariScripts-$VERSION.wasm"

(cd Xcode && xcodegen generate --quiet)

SETTINGS=(
  "MARKETING_VERSION=$VERSION"
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
  "GIT_COMMIT=$(git rev-parse --short HEAD)"
  "APP_BUNDLE_ID=$BUNDLE_ID"
)

xcode() {
  xcodebuild -quiet -project Xcode/ZeroBlocker.xcodeproj -configuration Release \
    -derivedDataPath "$DERIVED" "$@" "${SETTINGS[@]}"
}

notarize() {
  local result status id
  result="$(xcrun notarytool submit "$1" "${NOTARY_CREDENTIALS[@]}" --wait --timeout 45m --output-format json)"
  status="$(plutil -extract status raw -o - - <<< "$result")"
  if [ "$status" != Accepted ]; then
    id="$(plutil -extract id raw -o - - <<< "$result")"
    echo "notarization of $(basename "$1") ended with status $status" >&2
    xcrun notarytool log "$id" "${NOTARY_CREDENTIALS[@]}" >&2 || true
    return 1
  fi
}

team_entitlements() {
  local source copy kind
  for source in Xcode/*/macOS.entitlements; do
    copy="$WORK/entitlements/$(basename "$(dirname "$source")")/macOS.entitlements"
    mkdir -p "$(dirname "$copy")"
    cp "$source" "$copy"
    for kind in read-only read-write; do
      /usr/libexec/PlistBuddy -c "Delete :com.apple.security.temporary-exception.files.home-relative-path.$kind" \
        "$copy" > /dev/null 2>&1 || true
    done
  done
}

build_macos() {
  local app="$WORK/export/ZeroBlocker.app"
  if [ "$MODE" = signed ]; then
    team_entitlements
    xcode -scheme ZeroBlockerHost_macOS -destination 'generic/platform=macOS' \
      -archivePath "$WORK/app.xcarchive" "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" \
      CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$IDENTITY" \
      "MACOS_ENTITLEMENTS_ROOT=$WORK/entitlements" archive
    cp Xcode/ExportOptions.plist "$WORK/ExportOptions.plist"
    plutil -insert teamID -string "$DEVELOPMENT_TEAM" "$WORK/ExportOptions.plist"
    xcodebuild -quiet -exportArchive -archivePath "$WORK/app.xcarchive" \
      -exportOptionsPlist "$WORK/ExportOptions.plist" -exportPath "$WORK/export"
    if [ "$(plutil -extract SUPublicEDKey raw -o - "$app/Contents/Info.plist")" != "$SPARKLE_KEY" ]; then
      echo "the app's SUPublicEDKey differs from SPARKLE_PUBLIC_KEY" >&2
      return 1
    fi
    ./scripts/check-signing.sh "$app" "$DEVELOPMENT_TEAM"
  else
    xcode -scheme ZeroBlockerHost_macOS -destination 'generic/platform=macOS' \
      -archivePath "$WORK/app.xcarchive" DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
      CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=NO archive
    mkdir -p "$WORK/export"
    ditto "$WORK/app.xcarchive/Products/Applications/ZeroBlocker.app" "$app"
  fi
  codesign --verify --deep --strict "$app"
  ./scripts/check-free-build.sh "$app"

  if [ "$MODE" = signed ]; then
    ditto -c -k --keepParent "$app" "$WORK/submit.zip"
    notarize "$WORK/submit.zip"
    xcrun stapler staple -q "$app"
    spctl --assess --type execute "$app"
    ./scripts/make-dmg.sh "$app" "$OUT/ZeroBlocker-$VERSION.dmg" --identity "$IDENTITY"
    notarize "$OUT/ZeroBlocker-$VERSION.dmg"
    xcrun stapler staple -q "$OUT/ZeroBlocker-$VERSION.dmg"
    spctl --assess --type open --context context:primary-signature "$OUT/ZeroBlocker-$VERSION.dmg"
  else
    ./scripts/make-dmg.sh "$app" "$OUT/ZeroBlocker-$VERSION-unsigned.dmg" --adhoc
  fi
}

sign_ios_bundle() {
  local bundle="$1" source="$2" identifier entitlements
  identifier="$(plutil -extract CFBundleIdentifier raw -o - "$bundle/Info.plist")"
  entitlements="$WORK/$source.entitlements"
  sed -e "s/\$(APP_GROUP_ID)/$GROUP_ID/g" -e "s/\$(APP_BUNDLE_ID)/$BUNDLE_ID/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$identifier/g" "Xcode/$source/iOS.entitlements" > "$entitlements"
  if grep -Fq '$(' "$entitlements"; then
    echo "Xcode/$source/iOS.entitlements has a variable this script does not expand" >&2
    return 1
  fi
  codesign --force --sign - --generate-entitlement-der --entitlements "$entitlements" "$bundle" 2> "$WORK/codesign.log" ||
    { cat "$WORK/codesign.log" >&2; return 1; }
}

build_ios() {
  local app="$WORK/Payload/ZeroBlocker.app" item
  xcode -scheme ZeroBlockerHost_iOS -destination 'generic/platform=iOS' \
    CODE_SIGNING_ALLOWED=NO build
  mkdir -p "$WORK/Payload"
  ditto "$DERIVED/Build/Products/Release-iphoneos/ZeroBlocker.app" "$app"
  find "$app" -name embedded.mobileprovision -delete
  ./scripts/check-free-build.sh "$app"

  for item in "$app"/Frameworks/*; do
    [ -e "$item" ] || continue
    codesign --force --sign - "$item" 2> /dev/null
  done
  for item in "$app"/PlugIns/*.appex; do
    sign_ios_bundle "$item" "$(basename "$item" .appex)"
  done
  sign_ios_bundle "$app" ZeroBlockerHost
  codesign --verify --deep --strict "$app"
  (cd "$WORK" && zip -qry "$OUT/ZeroBlocker-$VERSION.ipa" Payload)
}

build_macos
build_ios
./scripts/checksums.sh "$OUT"
