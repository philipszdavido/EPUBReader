#!/usr/bin/env bash
# Builds a universal macOS app without needing an Xcode project:  ./build.sh [run]
set -euo pipefail
cd "$(dirname "$0")"

BUILD_DIR="${BUILD_DIR:-dist/build}"
APP="$BUILD_DIR/EPUBReader.app"
rm -rf "$APP" "$BUILD_DIR/arm64" "$BUILD_DIR/x86_64"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "EPUBReaderIcon.icns" "$APP/Contents/Resources/EPUBReaderIcon.icns"

# SwiftUI macros (@State etc.) need the full Xcode toolchain, not just Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  if [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
    for X in /Applications/Xcode.app /Applications/Xcode-beta.app "$HOME/Applications/Xcode.app"; do
      if [[ -d "$X/Contents/Developer" ]]; then export DEVELOPER_DIR="$X/Contents/Developer"; break; fi
    done
  fi
fi
if [[ "$(xcrun xcode-select -p 2>/dev/null || xcode-select -p)" == *CommandLineTools* ]]; then
  echo "Xcode.app not found. Install Xcode from the App Store, open it once, then re-run." >&2
  exit 1
fi

PLUGIN_ARGS=()
PLAT="$(xcrun xcode-select -p)/Platforms/MacOSX.platform/Developer"
if [[ -x "$PLAT/usr/bin/swift-plugin-server" ]]; then
  PLUGIN_ARGS=(-external-plugin-path "$PLAT/usr/lib/swift/host/plugins#$PLAT/usr/bin/swift-plugin-server")
fi

for ARCH in arm64 x86_64; do
  mkdir -p "$BUILD_DIR/$ARCH"
  xcrun swiftc -O -parse-as-library -swift-version 5 \
    -target "$ARCH-apple-macos14.0" \
    ${PLUGIN_ARGS[@]+"${PLUGIN_ARGS[@]}"} \
    Sources/*.swift -o "$BUILD_DIR/$ARCH/EPUBReader"
done

lipo -create "$BUILD_DIR/arm64/EPUBReader" "$BUILD_DIR/x86_64/EPUBReader" \
  -output "$APP/Contents/MacOS/EPUBReader"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>EPUBReader</string>
  <key>CFBundleIdentifier</key><string>com.example.epubreader</string>
  <key>CFBundleName</key><string>EPUB Reader</string>
  <key>CFBundleIconFile</key><string>EPUBReaderIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key>
  <array><dict>
    <key>CFBundleTypeName</key><string>EPUB Book</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>org.idpf.epub-container</string></array>
  </dict></array>
</dict></plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
if [[ "${1:-}" == "run" ]]; then open "$APP"; fi
