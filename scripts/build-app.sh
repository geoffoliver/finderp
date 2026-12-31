#!/bin/sh
# Builds and signs build/Finderp.app.
#
# Signing with a real identity lets macOS remember permissions between builds.
# Set FINDERP_SIGN_IDENTITY to choose one; the default is the first
# "Apple Development" identity, or ad-hoc signing if there is none.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

swift build -c release --product Finderp
bin=$(swift build -c release --show-bin-path)
app=build/Finderp.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Finderp" "$app/Contents/MacOS/Finderp"
cp scripts/Info.plist "$app/Contents/Info.plist"
cp finderp.icns "$app/Contents/Resources/finderp.icns"
# macOS shows this in the About window.
cp scripts/Credits.rtf "$app/Contents/Resources/Credits.rtf"

identity=${FINDERP_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')}
if [ -z "$identity" ]; then
    echo "No signing identity found. Signing ad hoc; macOS may ask for permissions again after each build." >&2
    identity=-
fi
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "Built $app"
