#!/usr/bin/env bash
# Builds a universal macOS app and packages it as a drag-to-Applications DMG.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

APP="dist/build/EPUBReader.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="dist/EPUBReader-${VERSION}-universal.dmg"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/epubreader-dmg.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT

mkdir -p dist
cp -R "$APP" "$STAGING/EPUB Reader.app"
ln -s /Applications "$STAGING/Applications"

hdiutil create \
  -volname "EPUB Reader" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG"

echo "Built $DMG"
