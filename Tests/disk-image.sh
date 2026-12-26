#!/bin/bash
# Makes disk images from a stand-in app and checks what is in them and that the layout was saved. Opens no window.
set -euo pipefail
kit="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
mounted=""
trap '[ -z "$mounted" ] || hdiutil detach "$mounted" >/dev/null 2>&1; rm -rf "$tmp"' EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }

mkdir "$tmp/files"
"$kit/opener/make-opener.sh" "$tmp/files/Some App.app" io.github.w0ts.test Library/Audio/Plug-Ins
codesign --force --sign - "$tmp/files/Some App.app"
mkdir "$tmp/files/Licences"
echo MIT > "$tmp/files/Licences/some.txt"

check() {
  local config="$1" background
  shift
  "$kit/dmg/make-dmg.sh" "$config" "$tmp/files" "$tmp/out.dmg" >/dev/null
  mounted="$tmp/mounted"
  mkdir -p "$mounted"
  hdiutil attach -nobrowse -readonly -mountpoint "$mounted" "$tmp/out.dmg" >/dev/null 2>&1
  for name in "$@"; do [ -e "$mounted/$name" ] || fail "$name is not in the image"; done
  codesign --verify --deep --strict "$mounted/Some App.app" || fail "the app's signature broke"
  background="$(python3 -c 'import plistlib, sys; d = open(sys.argv[1], "rb").read(); i = d.index(b"icvpblob") + 12; n = int.from_bytes(d[i - 4:i], "big"); print(plistlib.loads(d[i:i + n])["backgroundType"])' "$mounted/.DS_Store")"
  [ "$background" = 2 ] || fail "the background was not saved"
  hdiutil detach "$mounted" >/dev/null 2>&1
  mounted=""
}

echo '{"name": "Some App", "app": "build/Some App.app", "file": "Some-App-{version}", "dmg": {"accent": "#e8467c", "icon": "icon.icns", "extras": ["Licences"]}}' > "$tmp/usual.json"
check "$tmp/usual.json" "Some App.app" Applications Licences/some.txt

echo '{"name": "Some App", "app": "Some App.app", "file": "x", "dmg": {"accent": "#112233", "icon": "icon.icns", "height": 420, "items": [{"name": "Some App.app", "x": 100, "y": 200}, {"name": "VST3 for everyone", "link": "/Library/Audio/Plug-Ins", "x": 300, "y": 200}], "labels": [{"text": "A label", "x": 300, "y": 300}]}}' > "$tmp/items.json"
check "$tmp/items.json" "Some App.app" "VST3 for everyone"
[ ! -e "$tmp/mounted/Applications" ] || fail "items must replace the usual ones"

echo '{"name": "Some App", "app": "Some App.app", "file": "x", "dmg": {"accent": "#112233", "icon": "icon.icns", "items": [{"name": "Some App.app", "x": 330, "y": 196}], "arrows": []}}' > "$tmp/alone.json"
python3 "$kit/dmg/layout.py" "$tmp/alone.json" | grep -q '"arrows": \[\]' || fail "an app that installs itself needs no arrow"

echo '{"name": "X", "app": "X.app", "file": "x", "dmg": {"accent": "pink", "icon": "icon.icns"}}' > "$tmp/bad.json"
if python3 "$kit/dmg/layout.py" "$tmp/bad.json" >/dev/null 2>&1; then fail "a bad accent was accepted"; fi
# The zip, unpacked with plain unzip: no "._" files, and the signature holds.
xattr -w io.github.w0ts.test value "$tmp/files/Some App.app/Contents/Info.plist"
"$kit/scripts/make-zip.sh" "$tmp/files" "$tmp/out.zip"
mkdir "$tmp/unzipped"
unzip -q "$tmp/out.zip" -d "$tmp/unzipped"
[ -z "$(find "$tmp/unzipped" -name '._*')" ] || fail "the zip holds ._ files"
codesign --verify --deep --strict "$tmp/unzipped/Some App.app" || fail "the signature broke in the zip"
echo "disk images and zip: all checks passed"
