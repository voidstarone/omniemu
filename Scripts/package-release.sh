#!/bin/bash
# Makes a disk image of OmniEmu that opens on any Mac, from an archive made by
# Scripts/release.sh, and leaves it in dist/.
#
# The gun driver is left out: Apple has not allowed it outside the registered
# Macs, and one part that is not allowed keeps Apple from notarizing the rest.
# Everything else works without it, and light guns are turned off by default.
# To have them, people build the app themselves: docs/building-with-light-guns.md.
#
# Apple notarizes the app of an archive through the account Xcode is signed in
# to, so it opens like any other download. An app by itself is not notarized:
# people must allow it once under System Settings > Privacy & Security > Open
# Anyway.
#
# Usage: Scripts/package-release.sh <archive or app>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEAM_ID="KRJ5CMXKT5"

die() { echo "error: $*" >&2; exit 1; }

SOURCE="${1:-}"
[ -d "$SOURCE" ] || { echo "usage: Scripts/package-release.sh <archive or app>" >&2; exit 64; }
ARCHIVE=
[[ "$SOURCE" != *.xcarchive ]] || ARCHIVE="$SOURCE"
[ -z "$ARCHIVE" ] || SOURCE="$SOURCE/Products/Applications/OmniEmu.app"
[ -f "$SOURCE/Contents/Info.plist" ] || die "no app in $1"
"$ROOT/Scripts/check-bundle.sh" "$SOURCE"

IDENTITY="$(security find-identity -v -p codesigning |
    sed -n "s/^ *[0-9]*) \([0-9A-F]\{40\}\) \"Developer ID Application: .*($TEAM_ID)\"$/\1/p" | head -1)"
[ -n "$IDENTITY" ] || die "no Developer ID Application certificate in the keychain"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/image"
APP="$WORK/image/OmniEmu.app"
ditto "$SOURCE" "$APP"

rm -rf "$APP/Contents/Library/SystemExtensions"
find "$APP" -name embedded.provisionprofile -delete

# Signs one part with the entitlements it has, less those that are for
# development or need a provisioning profile.
sign() {
    local entitlements="$WORK/entitlements.plist" key
    codesign -d --entitlements - --xml "$1" > "$entitlements" 2>/dev/null || true
    if [ -s "$entitlements" ]; then
        for key in com.apple.security.get-task-allow com.apple.application-identifier \
            com.apple.developer.team-identifier com.apple.developer.system-extension.install; do
            /usr/libexec/PlistBuddy -c "Delete :$key" "$entitlements" >/dev/null 2>&1 || true
        done
        codesign --force --timestamp --options runtime --sign "$IDENTITY" --entitlements "$entitlements" "$1"
    else
        codesign --force --timestamp --options runtime --sign "$IDENTITY" "$1"
    fi
}

# Loose programs and libraries first, then the bundles around them, innermost
# first, as each signature covers what is inside.
echo "Signing..."
find "$APP" -type f -print0 | while IFS= read -r -d '' file; do
    case "$(file -b "$file")" in Mach-O*) sign "$file" ;; esac
done
find "$APP" -type d \( -name '*.app' -o -name '*.xpc' -o -name '*.framework' \) |
    awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2- |
    while IFS= read -r bundle; do sign "$bundle"; done
codesign --verify --deep --strict "$APP"

# Xcode uploads archives only, so the app goes into a copy of its own.
notarize() {
    local archive="$WORK/OmniEmu.xcarchive" tries=0
    cp -Rc "$ARCHIVE" "$archive"
    rm -rf "$archive/Products/Applications/OmniEmu.app"
    ditto "$APP" "$archive/Products/Applications/OmniEmu.app"
    cat > "$WORK/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>method</key><string>developer-id</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM_ID</string>
</dict></plist>
PLIST
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$WORK/upload" \
        -exportOptionsPlist "$WORK/options.plist" -allowProvisioningUpdates > "$WORK/log" 2>&1 ||
        { tail -20 "$WORK/log" >&2; die "could not send the app to Apple"; }
    until xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$WORK/notarized" > "$WORK/log" 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -lt 45 ] || { tail -20 "$WORK/log" >&2; die "Apple has not notarized the app"; }
        rm -rf "$WORK/notarized"
        sleep 20
    done
    rm -rf "$APP"
    ditto "$WORK/notarized/OmniEmu.app" "$APP"
    xcrun stapler validate -q "$APP"
    spctl --assess --type execute --verbose "$APP"
}

if [ -n "$ARCHIVE" ]; then
    echo "Notarizing..."
    notarize
else
    echo "warning: not notarized; people must choose Open Anyway in System Settings" >&2
fi

VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
IMAGE="$ROOT/dist/OmniEmu-$VERSION.dmg"
mkdir -p "$ROOT/dist"
[ ! -e "$IMAGE" ] || die "$IMAGE exists already; move it away first"
ln -s /Applications "$WORK/image/Applications"
hdiutil create -quiet -volname OmniEmu -srcfolder "$WORK/image" -format UDZO "$WORK/OmniEmu.dmg"
codesign --timestamp --sign "$IDENTITY" "$WORK/OmniEmu.dmg"

mv "$WORK/OmniEmu.dmg" "$IMAGE"
echo "Made: $IMAGE"
