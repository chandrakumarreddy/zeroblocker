#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 1 ] || [ ! -d "$1" ]; then
  echo "usage: checksums.sh DIRECTORY" >&2
  exit 2
fi

cd "$1"
rm -f checksums.txt
shopt -s nullglob
FILES=(ZeroBlocker-*.dmg ZeroBlocker-*.ipa SafariScripts-*.wasm)
if [ ${#FILES[@]} -eq 0 ]; then
  echo "no release files in $1" >&2
  exit 1
fi
shasum -a 256 "${FILES[@]}" > checksums.txt
shasum -a 256 --check --quiet checksums.txt
