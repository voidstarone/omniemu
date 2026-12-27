#!/bin/bash
# Build Mamer.app and the sinden-helper from the Xcode project, assemble
# them into dist/Mamer.app, and sign with a stable identity.
#
# A stable Apple Development identity keeps the designated requirement
# constant across rebuilds, so macOS TCC (Documents, network volumes)
# remembers grants instead of re-prompting after every build.
#
# Usage:
#   Scripts/make-app.sh            build and sign
#   Scripts/make-app.sh --open     build, sign, and launch
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/.build"
PRODUCTS="$BUILD_DIR/Build/Products/Release"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/Mamer.app"

xcodebuild -project "$ROOT/Mamer.xcodeproj" -scheme Mamer \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR" \
    -allowProvisioningUpdates \
    build

rm -rf "$APP"
mkdir -p "$DIST_DIR"
cp -R "$PRODUCTS/Mamer.app" "$APP"

# The helpers live next to the app executable, as the old SwiftPM bundle did.
cp "$PRODUCTS/sinden-helper" "$APP/Contents/MacOS/sinden-helper"
cp "$PRODUCTS/gun-calibrator" "$APP/Contents/MacOS/gun-calibrator"
cp "$PRODUCTS/pad-lister" "$APP/Contents/MacOS/pad-lister"

# Sign with a stable identity. Ad-hoc signing gives the app a fresh cdhash
# on every rebuild, so TCC sees a new app each time and re-prompts.
# Two Apple Development certs share a display name in the keychain, so
# pick the identity by SHA-1 hash, not by name.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/^[[:space:]]*[0-9]) \([0-9A-F]\{40\}\) "Apple Development:.*/\1/p' | head -1)}"
if [ -n "$CODESIGN_IDENTITY" ]; then
    # The xcodebuild output is fully signed (app, embedded dext, daemon
    # bundle). Adding gun-daemon breaks the app seal, so capture the
    # app's Xcode-applied entitlements and re-sign the app LAST without
    # --deep so every nested signature stays untouched.
    APP_ENTITLEMENTS="$(mktemp)"
    codesign -d --entitlements :- "$APP" > "$APP_ENTITLEMENTS" 2>/dev/null || true
    codesign --force --sign "$CODESIGN_IDENTITY" --entitlements "$APP_ENTITLEMENTS" "$APP"
    rm -f "$APP_ENTITLEMENTS"
else
    echo "warning: no Apple Development identity found; falling back to ad-hoc signing (TCC re-prompts after each rebuild)" >&2
    codesign --force --deep --sign - "$APP"
fi

echo "Built: $APP"

if [[ "${1:-}" == "--open" ]]; then
	open "$APP"
fi
