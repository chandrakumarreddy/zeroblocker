#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 << 'USAGE'
usage: update-altstore.sh --ipa FILE --notes FILE --output FILE [--previous FILE]

App details come from altstore.json in the repository. Older versions come from --previous.
USAGE
  exit 2
}

IPA="" NOTES="" OUTPUT="" PREVIOUS=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --ipa) IPA="$2" ;;
    --notes) NOTES="$2" ;;
    --output) OUTPUT="$2" ;;
    --previous) PREVIOUS="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[ -f "$IPA" ] && [ -f "$NOTES" ] && [ -n "$OUTPUT" ] || usage

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ditto -x -k "$IPA" "$WORK/ipa"

python3 - "$ROOT/altstore.json" "$IPA" "$NOTES" "$OUTPUT" "$PREVIOUS" "$WORK/ipa" << 'PY'
import datetime
import glob
import json
import os
import plistlib
import subprocess
import sys

template, ipa, notes, output, previous, unpacked = sys.argv[1:]


def info(bundle):
    with open(os.path.join(bundle, "Info.plist"), "rb") as file:
        return plistlib.load(file)


apps = glob.glob(os.path.join(unpacked, "Payload", "*.app"))
if len(apps) != 1:
    sys.exit(f"expected one app in {ipa}")
bundles = apps + glob.glob(os.path.join(apps[0], "PlugIns", "*.appex"))

entitlements = set()
privacy = {}
for bundle in bundles:
    signed = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", bundle], capture_output=True, check=True
    ).stdout
    if signed:
        entitlements.update(plistlib.loads(signed))
    privacy.update({k: v for k, v in info(bundle).items() if k.endswith("UsageDescription")})

with open(template, encoding="utf-8") as file:
    source = json.load(file)
app = source["apps"][0]
details = info(apps[0])
if details["CFBundleIdentifier"] != app["bundleIdentifier"]:
    sys.exit(f"bundle ID {details['CFBundleIdentifier']} does not match altstore.json")

versions = []
if previous and os.path.getsize(previous):
    with open(previous, encoding="utf-8") as file:
        versions = json.load(file)["apps"][0]["versions"]

version = details["CFBundleShortVersionString"]
with open(notes, encoding="utf-8") as file:
    description = file.read().strip()
entry = {
    "version": version,
    "buildVersion": details["CFBundleVersion"],
    "marketingVersion": version,
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": description,
    "downloadURL": f"{source['website']}/releases/download/v{version}/{os.path.basename(ipa)}",
    "size": os.path.getsize(ipa),
    "minOSVersion": details["MinimumOSVersion"],
}
app["versions"] = [entry] + [v for v in versions if v["version"] != version]
app["appPermissions"] = {
    "entitlements": sorted(entitlements - {"application-identifier", "com.apple.developer.team-identifier"}),
    "privacy": privacy,
}

with open(output, "w", encoding="utf-8") as file:
    json.dump(source, file, indent=2, ensure_ascii=False)
    file.write("\n")
PY
