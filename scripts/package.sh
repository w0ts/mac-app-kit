#!/bin/bash
# Usage: scripts/package.sh <mac-app.json> <version>     from the app's repo, once its app is built and signed
#
# Notarizes the app, then leaves in dist/ what people download (.dmg) and what the app's updater installs (.zip), each
# with its .sha256. Environment (all optional):
#   DEVELOPER_ID_APP, CODESIGN_KEYCHAIN                 sign the disk image
#   NOTARY_APPLE_ID, NOTARY_TEAM_ID, NOTARY_PASSWORD    all three: the app and the disk image are notarized and stapled
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <mac-app.json> <version>" >&2; exit 1; }
config="$1"
version="${2#v}"
kit="$(cd "$(dirname "$0")/.." && pwd)"
setting() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$config" "$1"; }

app="$(setting app)"
name="$(setting file)"
name="${name//\{version\}/$version}"
extras="$(setting extras)"
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }
built="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[ "$built" = "$version" ] || { echo "the app says it is version $built, not $version" >&2; exit 1; }

"$kit/scripts/sign.sh" --notarize-only "$app"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/files"
[ -z "$extras" ] || ditto "$extras" "$work/files"
ditto "$app" "$work/files/$(basename "$app")"

rm -rf dist
mkdir dist
"$kit/scripts/make-zip.sh" "$work/files" "dist/$name.zip"
"$kit/dmg/make-dmg.sh" "$config" "$work/files" "dist/$name.dmg"
"$kit/scripts/sign.sh" "dist/$name.dmg"
(cd dist && for file in "$name.dmg" "$name.zip"; do shasum -a 256 "$file" > "$file.sha256"; done)
ls -l dist
