#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
BLOOD_TAG="v0.0.25"
WORK="$ROOT/.build"
TOOL="$WORK/blood_swift-$BLOOD_TAG"
SLICES="$WORK/slices"
OUT="$ROOT/swift/SafariCore"
ENTRY="blood_safari_extension.safari_capi.c_api"

mkdir -p "$WORK"

if [ ! -x "$TOOL" ]; then
  SRC="$WORK/blood-src"
  LAYOUT="$WORK/blood-swift"
  rm -rf "$SRC" "$LAYOUT"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$BLOOD_TAG" \
    --filter=blob:none --sparse https://github.com/anomalyco/blood.git "$SRC"
  git -C "$SRC" sparse-checkout set std tools/blood-swift
  mkdir -p "$LAYOUT/tools"
  cp -R "$SRC/std" "$LAYOUT/std"
  cp -R "$SRC/tools/blood-swift" "$LAYOUT/tools/blood-swift"
  printf 'Workspace { members: ["std", "tools/blood-swift"] }\n' > "$LAYOUT/workspace.blood"
  (
    cd "$LAYOUT"
    blood --db "$WORK/db-tool" load "$LAYOUT"
    blood --db "$WORK/db-tool" build blood_swift.main --dev -o "$TOOL"
  )
fi

blood pkg fetch

PACKAGE_DIR="$(blood pkg info blood_safari_extension | sed -n 's/^ *cached: //p')"
SCHEMA="$PACKAGE_DIR/src/safari_capi/schema.binding"
if [ ! -f "$SCHEMA" ]; then
  echo "schema.binding not found at $SCHEMA" >&2
  exit 1
fi

rm -rf "$SLICES"
for target in macos-arm64 ios-arm64 ios-sim-arm64 visionos-arm64 visionos-sim-arm64; do
  mkdir -p "$SLICES/$target"
  blood build "$ENTRY" --target "$target" --emit staticlib \
    --emit-header "$SLICES/$target/safari_core.h" -o "$SLICES/$target/libCSafariCore.a"
  cmp "$SLICES/macos-arm64/safari_core.h" "$SLICES/$target/safari_core.h"
done

mkdir -p "$ROOT/swift"
"$TOOL" generate --schema "$SCHEMA" --header "$SLICES/macos-arm64/safari_core.h" \
  --out "$OUT" --release --platforms macos,ios,visionos --tests "$ROOT/tests/SafariCoreTests"
"$TOOL" package --module SafariCore --platforms macos,ios,visionos --out "$OUT" --headers "$OUT/Sources/CSafariCore" \
  --slice "macos-arm64=$SLICES/macos-arm64/libCSafariCore.a" \
  --slice "ios-arm64=$SLICES/ios-arm64/libCSafariCore.a" \
  --slice "ios-arm64-simulator=$SLICES/ios-sim-arm64/libCSafariCore.a" \
  --slice "visionos-arm64=$SLICES/visionos-arm64/libCSafariCore.a" \
  --slice "visionos-arm64-simulator=$SLICES/visionos-sim-arm64/libCSafariCore.a"
