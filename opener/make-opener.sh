#!/bin/bash
# Usage: opener/make-opener.sh <out.app> <bundle id> <folder in the home, e.g. Library/Audio/Plug-Ins>
#
# Makes a tiny app that opens that folder of whoever is logged in (and creates it when missing), for a disk image: a
# link holds one fixed path and cannot say "home". Sign it with scripts/sign.sh; the image's notarization covers it.
set -euo pipefail

[ $# -eq 3 ] || { echo "usage: $0 <out.app> <bundle id> <folder in the home>" >&2; exit 1; }
app="$1"
here="$(cd "$(dirname "$0")" && pwd)"
name="$(basename "$app" .app)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do swiftc -O -target "$arch-apple-macos14.0" -o "$tmp/$arch" "$here/main.swift"; done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/Contents/MacOS/opener"
cp /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns "$app/Contents/Resources/icon.icns"
python3 - "$app/Contents/Info.plist" "$name" "$2" "$3" <<'PY'
import plistlib
import sys

path, name, identifier, folder = sys.argv[1:]
with open(path, "wb") as file:
    plistlib.dump({
        "CFBundleName": name, "CFBundleIdentifier": identifier, "CFBundleExecutable": "opener",
        "CFBundlePackageType": "APPL", "CFBundleIconFile": "icon", "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1", "LSMinimumSystemVersion": "14.0", "LSUIElement": True, "FolderToOpen": folder,
    }, file)
PY
