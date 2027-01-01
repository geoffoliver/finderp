#!/bin/sh
# Builds and signs build/Finderp.app.
#
# Signing with a real identity lets macOS remember permissions between builds.
# Set FINDERP_SIGN_IDENTITY to choose one; the default is the first "Apple
# Development" identity, then "Developer ID Application", then ad hoc.
#
# release.sh also sets FINDERP_VERSION, which builds that version for both
# Apple silicon and Intel, with Apple's timestamp in the signature.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
version=${FINDERP_VERSION:-}

build=.build
set -- -c release --product Finderp
if [ -n "$version" ]; then
    build=.build/universal
    set -- "$@" --arch arm64 --arch x86_64 --scratch-path "$build"
fi
swift build "$@"
bin=$(swift build "$@" --show-bin-path)
app=build/Finderp.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/Finderp" "$app/Contents/MacOS/Finderp"
cp scripts/Info.plist "$app/Contents/Info.plist"
cp finderp.icns "$app/Contents/Resources/finderp.icns"
# The finderp command for Terminal, which Settings links to.
mkdir -p "$app/Contents/Resources/bin"
cp scripts/finderp "$app/Contents/Resources/bin/finderp"
# Icons are never shown larger than 256 pixels. Any without a picture are drawn.
mkdir -p "$app/Contents/Resources/Icons/platinum"
for name in folder disk server trash-empty trash-full; do
    picture=$app/Contents/Resources/Icons/platinum/$name.png
    # sips reports success even if it could not read the picture.
    sips -Z 256 "icons/platinum/$name.png" --out "$picture" >/dev/null
    [ -s "$picture" ] || { echo "icons/platinum/$name.png is missing or cannot be read." >&2; exit 1; }
done
# macOS shows this in the About window.
cp scripts/Credits.rtf "$app/Contents/Resources/Credits.rtf"
sparkle=$app/Contents/Frameworks/Sparkle.framework
cp "$build/artifacts/sparkle/Sparkle/LICENSE" "$app/Contents/Resources/Sparkle License.txt"
ditto "$bin/Sparkle.framework" "$sparkle"
# Only sandboxed apps use these.
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
if [ -n "$version" ]; then
    plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
    # Without these there is no Check for Updates: an update would replace a
    # copy that someone built themselves.
    plutil -insert SUFeedURL -string "$FINDERP_FEED" "$app/Contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$FINDERP_UPDATE_KEY" "$app/Contents/Info.plist"
fi

identity=${FINDERP_SIGN_IDENTITY:-}
for kind in "Apple Development" "Developer ID Application"; do
    [ -n "$identity" ] || identity=$(security find-identity -v -p codesigning | awk -v kind="$kind" 'index($0, kind) { print $2; exit }')
done
if [ -z "$identity" ]; then
    echo "No signing identity found. Signing ad hoc; macOS may ask for permissions again after each build." >&2
    identity=-
fi
# The hardened runtime, which Apple requires of downloads, blocks asking Finder
# to empty the Trash unless the entitlements allow it.
# It also loads only frameworks of the same signer, which ad hoc signing has not.
set -- --force --sign "$identity"
if [ "$identity" != - ]; then set -- "$@" --options runtime; fi
if [ -n "$version" ]; then set -- "$@" --timestamp; fi
# Each signature covers what is inside, so the innermost come first.
for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do codesign "$@" "$part"; done
codesign "$@" --entitlements scripts/Finderp.entitlements "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
