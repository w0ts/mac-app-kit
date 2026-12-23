#!/usr/bin/env bash
# Usage: scripts/sign.sh <image.dmg>
#        scripts/sign.sh <App.app> <entitlements.plist>   for an app that Xcode does not sign
#        scripts/sign.sh --notarize-only <App.app>        for an app that is signed already
#
# Signs an app bundle or a disk image for distribution.
#
# With DEVELOPER_ID_APP set (the name or SHA-1 of a "Developer ID Application"
# identity), it signs with that identity and a secure timestamp:
#
# - an app: every Mach-O file inside it first (found by content, not by name,
#   so nested code would be covered too), then
#   the bundle with the hardened runtime and the given entitlements;
# - a disk image: the image itself.
#
# When NOTARY_APPLE_ID, NOTARY_TEAM_ID and NOTARY_PASSWORD (an app-specific
# password) are set too, it sends the result to Apple's notary service, waits
# for the verdict, staples the ticket and checks it with Gatekeeper.
#
# CODESIGN_KEYCHAIN names the keychain holding the identity (default: the
# login keychain), so a second copy of the identity elsewhere in the search
# list is never picked by mistake.
#
# Without DEVELOPER_ID_APP it signs ad hoc, as builds from forks do: the app
# runs on the machine that built it, and macOS refuses it once downloaded.
set -euo pipefail

notarize_only=false
[[ "${1:-}" == --notarize-only ]] && { notarize_only=true; shift; }
[[ $# -ge 1 ]] || { echo "usage: $0 [--notarize-only] <app|dmg> [entitlements.plist]" >&2; exit 1; }
target="${1%/}"
[[ -e "$target" ]] || { echo "error: $target does not exist" >&2; exit 1; }
entitlements="${2:-}"
identity="${DEVELOPER_ID_APP:-}"
keychain="${CODESIGN_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

case "$target" in
    *.app) kind=app ;;
    *.dmg) kind=dmg ;;
    *) echo "error: $target is neither an .app nor a .dmg" >&2; exit 1 ;;
esac

notarizing() {
    [[ -n "${NOTARY_APPLE_ID:-}" && -n "${NOTARY_TEAM_ID:-}" && -n "${NOTARY_PASSWORD:-}" ]]
}

sign_with_identity() {
    /usr/bin/codesign --force --timestamp --keychain "$keychain" --sign "$identity" "$@"
}

sign_app() {
    local main
    main="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$target/Contents/Info.plist")"
    echo "Signing the Mach-O files inside $target"
    while IFS= read -r -d '' file; do
        [[ "$file" == "$target/Contents/MacOS/$main" ]] && continue
        if [[ "$(/usr/bin/file -b "$file")" == *Mach-O* ]]; then
            echo "  $file"
            sign_with_identity --options runtime "$file"
        fi
    done < <(/usr/bin/find "$target/Contents" -type f -print0)
    echo "Signing $target with the hardened runtime"
    sign_with_identity --options runtime --entitlements "$entitlements" "$target"
    /usr/bin/codesign --verify --deep --strict --verbose=2 "$target"
}

notarize() {
    local upload="$target" work result id status attempt
    work="$(mktemp -d)"
    # The notary service takes a zip, a disk image or an installer package.
    if [[ "$kind" == app ]]; then
        upload="$work/$(basename "$target" .app).zip"
        /usr/bin/ditto -c -k --keepParent "$target" "$upload"
    fi
    echo "Sending $(basename "$upload") to the notary service"
    result="$work/result.json"
    # notarytool exits non-zero when it cannot reach Apple (a rejected submission exits 0 with its status in
    # the JSON). The service times out for a minute now and then (2026-12-10): try three times before giving up.
    for attempt in 1 2 3; do
        if /usr/bin/xcrun notarytool submit "$upload" \
            --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD" \
            --wait --output-format json > "$result"; then
            break
        fi
        if [[ $attempt == 3 ]]; then
            rm -rf "$work"
            echo "error: could not reach the notary service after 3 attempts" >&2
            exit 1
        fi
        echo "The notary service did not answer (attempt $attempt of 3), trying again in 30 seconds"
        sleep 30
    done
    id="$(/usr/bin/plutil -extract id raw -o - "$result")"
    status="$(/usr/bin/plutil -extract status raw -o - "$result")"
    echo "Submission $id: $status"
    if [[ "$status" != Accepted ]]; then
        /usr/bin/xcrun notarytool log "$id" \
            --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD" || true
        rm -rf "$work"
        echo "error: the notary service did not accept $target" >&2
        exit 1
    fi
    rm -rf "$work"
    /usr/bin/xcrun stapler staple "$target"
    /usr/bin/xcrun stapler validate "$target"
    if [[ "$kind" == app ]]; then
        /usr/sbin/spctl --assess --type execute --verbose=2 "$target"
    else
        /usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$target"
    fi
}

if $notarize_only; then
    /usr/bin/codesign --verify --deep --strict --verbose=2 "$target"
elif [[ -z "$identity" ]]; then
    echo "DEVELOPER_ID_APP is not set: signing $target ad hoc"
    if [[ "$kind" == app ]]; then
        /usr/bin/codesign --force --deep --sign - "$target"
        /usr/bin/codesign --verify --deep --strict "$target"
    fi
    exit 0
elif [[ "$kind" == app ]]; then
    [[ -f "$entitlements" ]] || { echo "error: an app needs its entitlements file" >&2; exit 1; }
    sign_app
else
    echo "Signing $target"
    sign_with_identity "$target"
    /usr/bin/codesign --verify --strict --verbose=2 "$target"
fi

if notarizing; then
    notarize
else
    echo "NOTARY_APPLE_ID, NOTARY_TEAM_ID or NOTARY_PASSWORD is not set: not notarized"
fi
