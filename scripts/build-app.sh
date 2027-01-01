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

set -- -c release --product Finderp
if [ -n "$version" ]; then set -- "$@" --arch arm64 --arch x86_64 --scratch-path .build/universal; fi
swift build "$@"
bin=$(swift build "$@" --show-bin-path)
app=build/Finderp.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Finderp" "$app/Contents/MacOS/Finderp"
cp scripts/Info.plist "$app/Contents/Info.plist"
cp finderp.icns "$app/Contents/Resources/finderp.icns"
# macOS shows this in the About window.
cp scripts/Credits.rtf "$app/Contents/Resources/Credits.rtf"
if [ -n "$version" ]; then
    plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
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
set -- --force --sign "$identity" --options runtime --entitlements scripts/Finderp.entitlements
if [ -n "$version" ]; then set -- "$@" --timestamp; fi
codesign "$@" "$app"
codesign --verify --strict "$app"
echo "Built $app"
