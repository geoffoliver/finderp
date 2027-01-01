#!/bin/sh
# Makes build/Finderp.zip, ready to download: both kinds of Mac, signed with
# the Developer ID, and notarized by Apple.
#
#   scripts/release.sh 1.2                 build, sign, notarize
#   scripts/release.sh 1.2 --no-notarize   stop before sending it to Apple
#
# Notarizing uses a saved login. Save it once with
#   xcrun notarytool store-credentials finderp --team-id 8F5SLDK3C7
# NOTARY_KEYCHAIN names the keychain file if it is not the login keychain.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
version=${1:-}
if ! printf '%s\n' "$version" | grep -qE '^[0-9]+(\.[0-9]+){1,2}$'; then
    echo "Usage: scripts/release.sh 1.2 [--no-notarize]" >&2
    exit 2
fi
case ${2:-} in ""|--no-notarize) ;; *) echo "Unknown option: $2" >&2; exit 2 ;; esac

identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ { print $2; exit }')
if [ -z "$identity" ]; then
    echo "No Developer ID Application certificate with its private key was found." >&2
    exit 1
fi
FINDERP_SIGN_IDENTITY=$identity FINDERP_VERSION=$version scripts/build-app.sh

app=build/Finderp.app zip=build/Finderp.zip
for arch in arm64 x86_64; do
    lipo -archs "$app/Contents/MacOS/Finderp" | grep -qw "$arch" || { echo "The app is missing $arch." >&2; exit 1; }
done
pack() { rm -f "$zip"; ditto -c -k --keepParent "$app" "$zip"; }
pack
if [ "${2:-}" = --no-notarize ]; then
    echo "Built $zip, NOT notarized. Do not give it to anyone."
    exit
fi

set -- --keychain-profile finderp
if [ -n "${NOTARY_KEYCHAIN:-}" ]; then set -- "$@" --keychain "$NOTARY_KEYCHAIN"; fi
# A rejected app does not always fail the command, so read the answer.
answer=$(xcrun notarytool submit "$zip" "$@" --wait --timeout 30m --output-format json) || { echo "$answer"; exit 1; }
echo "$answer"
field() { printf '%s' "$answer" | plutil -extract "$1" raw -o - -; }
if [ "$(field status)" != Accepted ]; then
    xcrun notarytool log "$(field id)" "$@" || true
    exit 1
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
pack
echo "Built $zip"
