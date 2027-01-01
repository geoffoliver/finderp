#!/bin/sh
# Makes build/Finderp.zip, ready to download: both kinds of Mac, signed with
# the Developer ID, and notarized by Apple. Also makes build/appcast.xml, which
# tells installed copies about it.
#
#   scripts/release.sh 1.2                 build, sign, notarize
#   scripts/release.sh 1.2 --no-notarize   stop before sending it to Apple
#
# Notarizing uses a saved login. Save it once with
#   xcrun notarytool store-credentials finderp --team-id 8F5SLDK3C7
# SPARKLE_PRIVATE_KEY signs the update. Without it there is no appcast.xml.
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
repository=https://github.com/geoffoliver/finderp
# Installed copies trust only updates signed with the other half of this key.
FINDERP_UPDATE_KEY=xnM52JuUPCK8g+245/VOf2JAvEIE4EGgsW/bmLA1wyQ= \
FINDERP_FEED=$repository/releases/latest/download/appcast.xml \
FINDERP_SIGN_IDENTITY=$identity FINDERP_VERSION=$version scripts/build-app.sh

app=build/Finderp.app zip=build/Finderp.zip
for arch in arm64 x86_64; do
    lipo -archs "$app/Contents/MacOS/Finderp" | grep -qw "$arch" || { echo "The app is missing $arch." >&2; exit 1; }
done
pack() { rm -f "$zip"; ditto -c -k --keepParent "$app" "$zip"; }
# Signs the zip, so it must come after the last change to it.
list() {
    rm -f build/appcast.xml
    if [ -z "${SPARKLE_PRIVATE_KEY:-}" ]; then echo "No SPARKLE_PRIVATE_KEY, so no appcast.xml."; return; fi
    folder=$(mktemp -d)
    cp "$zip" "$folder"
    printf '%s' "$SPARKLE_PRIVATE_KEY" | .build/universal/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - \
        --download-url-prefix "$repository/releases/download/v$version/" --link https://geoffoliver.github.io/finderp/ \
        --full-release-notes-url "$repository/releases" -o build/appcast.xml "$folder"
    rm -rf "$folder"
    # A key that does not match leaves the signature out, and nobody could update.
    grep -q 'sparkle:edSignature=' build/appcast.xml || { echo "The update is not signed." >&2; exit 1; }
}
pack
if [ "${2:-}" = --no-notarize ]; then
    list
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
list
echo "Built $zip"
