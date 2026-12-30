#!/bin/bash
# Build OmniEmu.app from the Xcode project into dist/OmniEmu.app, and sign it
# with a stable identity. The result never updates itself; Scripts/release.sh
# makes builds that do.
#
# A stable Apple Development identity keeps the designated requirement
# constant across rebuilds, so macOS TCC (Documents, network volumes)
# remembers grants instead of re-prompting after every build.
#
# Usage:
#   Scripts/make-app.sh            build and sign
#   Scripts/make-app.sh --open     build, sign, and launch
#   Scripts/make-app.sh --private  build with what must not be given to others,
#                                  into dist/private; goes with --open
set -euo pipefail

PRIVATE=
OPEN=
for argument in "$@"; do
    case "$argument" in
        --private) PRIVATE=1 ;;
        --open) OPEN=1 ;;
        *) echo "usage: Scripts/make-app.sh [--private] [--open]" >&2; exit 64 ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/.build"
PRODUCTS="$BUILD_DIR/Build/Products/Release"
DIST_DIR="$ROOT/dist${PRIVATE:+/private}"
APP="$DIST_DIR/OmniEmu.app"

xcodebuild -project "$ROOT/OmniEmu.xcodeproj" -scheme OmniEmu \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR" \
    -allowProvisioningUpdates \
    OMNIEMU_BUILD_KIND="${PRIVATE:+OMNIEMU_PRIVATE}" \
    build

"$ROOT/Scripts/check-bundle.sh" ${PRIVATE:+--private} "$PRODUCTS/OmniEmu.app"

rm -rf "$APP"
mkdir -p "$DIST_DIR"
cp -R "$PRODUCTS/OmniEmu.app" "$APP"

# Sign with a stable identity. Ad-hoc signing gives the app a fresh cdhash
# on every rebuild, so TCC sees a new app each time and re-prompts.
# Two Apple Development certs share a display name in the keychain, so
# pick the identity by SHA-1 hash, not by name.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/^[[:space:]]*[0-9]) \([0-9A-F]\{40\}\) "Apple Development:.*/\1/p' | head -1)}"
if [ -n "$CODESIGN_IDENTITY" ]; then
    # The xcodebuild output is fully signed (app, helpers, embedded dext,
    # daemon). Xcode may have picked the other certificate, so sign the app
    # again with its own entitlements, without --deep so every nested
    # signature stays untouched.
    APP_ENTITLEMENTS="$(mktemp)"
    codesign -d --entitlements :- "$APP" > "$APP_ENTITLEMENTS" 2>/dev/null || true
    codesign --force --sign "$CODESIGN_IDENTITY" --entitlements "$APP_ENTITLEMENTS" "$APP"
    rm -f "$APP_ENTITLEMENTS"
else
    echo "warning: no Apple Development identity found; falling back to ad-hoc signing (TCC re-prompts after each rebuild)" >&2
    codesign --force --deep --sign - "$APP"
fi

echo "Built: $APP"

if [ -n "$OPEN" ]; then
	open "$APP"
fi
