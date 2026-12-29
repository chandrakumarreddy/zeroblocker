#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 1 ] || [ ! -d "$1" ]; then
  echo "usage: check-free-build.sh APP_PATH" >&2
  exit 2
fi

APP="${1%/}"
WORDING='(^|[^[:alnum:]_-])(subscribe|restore[ _-]?purchases?|premium|free[ _-]trial)($|[^[:alnum:]_-])'
SYMBOLS='SKPaymentQueue|SKProduct|SKStoreProductViewController|\$s.*[^0-9]8StoreKit|\$s8StoreKit'
FAILED=0
BINARIES=0

short_swift_strings() {
  otool -tv "$1" | python3 -c '
import re
import sys

registers = {}
chunks = []


def flush(name):
    if name in registers:
        chunks.append(registers.pop(name))


for line in sys.stdin:
    move = re.search(r"\tmov([zk]?)\t[xw](\d+), #(-?(?:0x)?[0-9a-f]+)(?:, lsl #(\d+))?", line)
    if not move:
        continue
    kind, name, value, shift = move.groups()
    shift = int(shift or 0)
    if kind != "k":
        flush(name)
        registers[name] = 0
    if name in registers:
        registers[name] &= ~(0xFFFF << shift) & (2**64 - 1)
        registers[name] |= (int(value, 0) << shift) & (2**64 - 1)
for name in list(registers):
    flush(name)

for index, tail in enumerate(chunks):
    length = tail >> 56 & 15
    if tail >> 60 != 14 or length < 7:
        continue
    for head in chunks[max(0, index - 4) : index + 5]:
        text = (head.to_bytes(8, "little") + tail.to_bytes(8, "little")[:7])[:length]
        if all(32 <= byte < 127 for byte in text):
            print(text.decode())
'
}

report() {
  echo "$1: $2" >&2
  FAILED=1
}

scan() {
  local file="$1" label="$2" pattern="$3" text="$4" match
  match="$(grep -aiEm 1 -- "$pattern" <<< "$text" || true)"
  if [ -n "$match" ]; then
    report "$file" "$label: ${match:0:160}"
  fi
}

while IFS= read -r -d '' file; do
  name="${file#"$APP"/}"
  case "$(file -b "$file")" in
    *Mach-O*)
      BINARIES=$((BINARIES + 1))
      libraries="$(otool -L "$file")"
      symbols="$(nm "$file" 2> /dev/null || true)"
      strings="$(otool -v -s __TEXT __cstring "$file")"
      scan "$name" "links StoreKit" '/StoreKit\.framework/|libswiftStoreKit' "$libraries"
      scan "$name" "StoreKit symbol" "$SYMBOLS" "$symbols"
      scan "$name" "StoreKit reference" 'SKPaymentQueue|StoreKit\.framework' "$strings"
      scan "$name" "purchase wording" "$WORDING" "$(short_swift_strings "$file")"
      scan "$name" "purchase wording" "$WORDING" "$(sed -E 's/^[0-9a-f]+[[:space:]]+//' <<< "$strings")"
      ;;
    *)
      case "$file" in
        *.strings | *.stringsdict | *.loctable | */Info.plist)
          if ! text="$(plutil -convert xml1 -o - "$file")"; then
            report "$name" "cannot be read"
            continue
          fi
          scan "$name" "purchase wording" "$WORDING" "$text"
          ;;
        *.html | */_locales/*/messages.json)
          scan "$name" "purchase wording" "$WORDING" "$(< "$file")"
          ;;
      esac
      ;;
  esac
done < <(find "$APP" -type f -print0)

if [ "$BINARIES" -eq 0 ]; then
  report "$APP" "no Mach-O binaries found"
fi
exit "$FAILED"
