#!/bin/zsh
# Builds the app and packages it as dist/Siliconbar-<version>.dmg
# (drag-to-Applications layout). Prints the SHA-256 for the Homebrew cask.
set -euo pipefail
cd "$(dirname "$0")/.."

./build.sh

APP="Siliconbar.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="dist/Siliconbar-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p dist
rm -f "$DMG"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -quiet -volname "Siliconbar" -srcfolder "$STAGE" -ov -format UDZO "$DMG"

echo "Built $(pwd)/$DMG"
shasum -a 256 "$DMG"
