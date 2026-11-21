#!/bin/bash
# Build Mamer.app from the SwiftPM release binaries.
#
# Wrapping the bare executables in an .app bundle with a stable bundle
# identifier and code signature makes macOS TCC attribute file access
# (Documents, network volumes) to Mamer the app. Permissions are then
# granted once per build instead of on every run.
#
# Usage:
#   Scripts/make-app.sh            build and sign
#   Scripts/make-app.sh --open     build, sign, and launch
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/.build/release"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/Mamer.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
VERSION="${MAMER_VERSION:-1.0}"
BUILD_NUM="${MAMER_BUILD:-1}"

swift build -c release --package-path "$ROOT"

rm -rf "$APP"
mkdir -p "$MACOS" "$CONTENTS/Resources"

cp "$BUILD_DIR/mamer" "$MACOS/mamer"
cp "$BUILD_DIR/sinden-helper" "$MACOS/sinden-helper"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>mamer</string>
	<key>CFBundleIdentifier</key>
	<string>com.tlee.Mamer</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Mamer</string>
	<key>CFBundleDisplayName</key>
	<string>Mamer</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$BUILD_NUM</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"

echo "Built: $APP"

if [[ "${1:-}" == "--open" ]]; then
	open "$APP"
fi
