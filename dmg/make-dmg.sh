#!/bin/bash
# Usage: dmg/make-dmg.sh <mac-app.json> <folder> <out.dmg>
#
# Makes the disk image people download from a folder holding the app and whatever else goes in. The window's look comes
# from the "dmg" part of mac-app.json (see README). dmgbuild writes the layout straight into the image, so no Finder
# window opens. Not create-dmg: it has Finder save the layout, and Finder on macOS 27.3 leaves out the background and
# the icon size.
set -euo pipefail

[ $# -eq 3 ] || { echo "usage: $0 <mac-app.json> <folder> <out.dmg>" >&2; exit 1; }
config="$1"
folder="$2"
out="$3"
here="$(cd "$(dirname "$0")" && pwd)"
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || { echo "the disk image needs Python 3.11 or later" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

PYTHONDONTWRITEBYTECODE=1 python3 "$here/layout.py" "$config" > "$tmp/layout.json"
swift "$here/render-background.swift" "$tmp/layout.json" "$tmp"
# One TIFF holding both resolutions, so Retina screens get the @2x image.
tiffutil -cathidpicheck "$tmp/background.png" "$tmp/background@2x.png" -out "$tmp/background.tiff" >/dev/null

python3 -m venv "$tmp/venv"
"$tmp/venv/bin/pip" install --quiet --disable-pip-version-check --require-hashes -r "$here/requirements.txt"
rm -f "$out"
PYTHONDONTWRITEBYTECODE=1 "$tmp/venv/bin/dmgbuild" -s "$here/settings.py" -D "kit=$here" -D "config=$config" \
  -D "folder=$folder" -D "background=$tmp/background.tiff" \
  "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["title"])' "$tmp/layout.json")" "$out"
