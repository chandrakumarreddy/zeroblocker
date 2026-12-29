#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 << 'USAGE'
usage: make-appcast.sh --dmg FILE --version VERSION --build NUMBER --notes FILE --output FILE
                       [--previous FILE] (--unsigned | --sign-tool PATH --public-key KEY)

The private EdDSA key is read from SPARKLE_PRIVATE_KEY.
USAGE
  exit 2
}

DMG="" VERSION="" BUILD="" NOTES="" OUTPUT="" PREVIOUS="" SIGN_TOOL="" PUBLIC_KEY="" UNSIGNED=0
while [ $# -gt 0 ]; do
  if [ "$1" = --unsigned ]; then
    UNSIGNED=1
    shift
    continue
  fi
  [ $# -ge 2 ] || usage
  case "$1" in
    --dmg) DMG="$2" ;;
    --version) VERSION="$2" ;;
    --build) BUILD="$2" ;;
    --notes) NOTES="$2" ;;
    --output) OUTPUT="$2" ;;
    --previous) PREVIOUS="$2" ;;
    --sign-tool) SIGN_TOOL="$2" ;;
    --public-key) PUBLIC_KEY="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[ -f "$DMG" ] && [ -f "$NOTES" ] && [ -n "$VERSION" ] && [ -n "$BUILD" ] && [ -n "$OUTPUT" ] || usage

SIGNATURE=""
if [ "$UNSIGNED" -eq 0 ]; then
  [ -x "$SIGN_TOOL" ] && [ -n "$PUBLIC_KEY" ] || usage
  if [ -z "${SPARKLE_PRIVATE_KEY:-}" ]; then
    echo "SPARKLE_PRIVATE_KEY is not set" >&2
    exit 1
  fi
  SIGNATURE="$(printf '%s\n' "$SPARKLE_PRIVATE_KEY" | env -u SPARKLE_PRIVATE_KEY "$SIGN_TOOL" --ed-key-file - -p "$DMG")"
  unset SPARKLE_PRIVATE_KEY
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  cat > "$WORK/verify.swift" << 'SWIFT'
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard let key = Data(base64Encoded: arguments[1]),
      let signature = Data(base64Encoded: arguments[2]),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
      publicKey.isValidSignature(signature, for: try Data(contentsOf: URL(fileURLWithPath: arguments[3])))
else {
    exit(1)
}
SWIFT
  if ! xcrun --sdk macosx swift "$WORK/verify.swift" "$PUBLIC_KEY" "$SIGNATURE" "$DMG"; then
    echo "the signature does not match SUPublicEDKey, so installed apps would reject this update" >&2
    exit 1
  fi
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MINIMUM_SYSTEM="$(sed -n 's/^ *macOS: "\(.*\)"$/\1/p' "$ROOT/Xcode/project.yml")"

python3 - "$DMG" "$VERSION" "$BUILD" "$NOTES" "$OUTPUT" "$PREVIOUS" "$SIGNATURE" "$MINIMUM_SYSTEM" << 'PY'
import email.utils
import os
import sys
import xml.etree.ElementTree as ET

dmg, version, build, notes, output, previous, signature, minimum_system = sys.argv[1:]
repository = "https://github.com/chandrakumarreddy/zeroblocker"
sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", sparkle)


def child(parent, tag, text, **attributes):
    element = ET.SubElement(parent, tag, attributes)
    element.text = text
    return element


if previous and os.path.getsize(previous):
    rss = ET.parse(previous).getroot()
    channel = rss.find("channel")
    if channel is None:
        sys.exit(f"{previous} is not an appcast")
else:
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    child(channel, "title", "ZeroBlocker")
    child(channel, "link", repository)
    child(channel, "language", "en")

items = channel.findall("item")
for item in items:
    if item.findtext(f"{{{sparkle}}}shortVersionString") == version:
        channel.remove(item)
    elif int(item.findtext(f"{{{sparkle}}}version")) >= int(build):
        sys.exit(f"build {build} is not newer than the published builds")

item = ET.Element("item")
child(item, "title", version)
child(item, "link", f"{repository}/releases/tag/v{version}")
child(item, "pubDate", email.utils.formatdate(usegmt=True))
child(item, f"{{{sparkle}}}version", build)
child(item, f"{{{sparkle}}}shortVersionString", version)
child(item, f"{{{sparkle}}}minimumSystemVersion", minimum_system)
child(item, f"{{{sparkle}}}hardwareRequirements", "arm64")
with open(notes, encoding="utf-8") as file:
    child(item, "description", file.read().strip(), **{f"{{{sparkle}}}format": "markdown"})
enclosure = {
    "url": f"{repository}/releases/download/v{version}/{os.path.basename(dmg)}",
    "length": str(os.path.getsize(dmg)),
    "type": "application/octet-stream",
}
if signature:
    enclosure[f"{{{sparkle}}}edSignature"] = signature
ET.SubElement(item, "enclosure", enclosure)

remaining = channel.findall("item")
channel.insert(list(channel).index(remaining[0]) if remaining else len(channel), item)
ET.indent(rss)
ET.ElementTree(rss).write(output, encoding="utf-8", xml_declaration=True)
PY
