#!/bin/bash
# Puts a disk image from Scripts/package-release.sh on GitHub as OmniEmu's
# latest release, with the signed appcast.xml by which copies of OmniEmu find it.
# Then updates the website, if its folder is on this Mac.
#
# Usage: Scripts/publish-release.sh <version> <release notes, a Markdown file>
#        OMNIEMU_SITE=folder says where the website is, if not in ../mamer-web
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="voidstarone/omniemu"
VERSION="${1:-}"
NOTES="${2:-}"
IMAGE="$ROOT/dist/OmniEmu-$VERSION.dmg"
TAG="v$VERSION"
SITE="${OMNIEMU_SITE:-$ROOT/../mamer-web}"

die() { echo "error: $*" >&2; exit 1; }
[ -n "$VERSION" ] && [ -f "$NOTES" ] || { echo "usage: Scripts/publish-release.sh <version> <notes.md>" >&2; exit 64; }
[ -f "$IMAGE" ] || die "no $IMAGE; make it with Scripts/package-release.sh"

WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
trap 'hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; rm -rf "$WORK"' EXIT

mkdir "$MOUNT" "$WORK/updates"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$IMAGE"
APP="$MOUNT/OmniEmu.app"
spctl --assess --type execute "$APP" || die "the app is not notarized"
BUILD="$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")"
FEED="$(plutil -extract SUFeedURL raw "$APP/Contents/Info.plist")"
hdiutil detach -quiet "$MOUNT"

# The source of a release is its tag, so it must be public and the one built.
COMMIT="$(git -C "$ROOT" ls-remote "https://github.com/$REPO.git" refs/heads/main | cut -f1)"
[ "$(git -C "$ROOT" rev-list --count "$COMMIT")" = "$BUILD" ] || die "build $BUILD is not what is on GitHub's main"

cp "$IMAGE" "$WORK/updates/"
cp "$NOTES" "$WORK/updates/OmniEmu-$VERSION.md"
"$ROOT/Vendor/Sparkle/bin/generate_appcast" --account com.tlee.OmniEmu --embed-release-notes \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --link "https://github.com/$REPO/releases" "$WORK/updates"
grep -q 'sparkle:edSignature=' "$WORK/updates/appcast.xml" || die "the update is not signed"

gh release create "$TAG" "$IMAGE" "$WORK/updates/appcast.xml" -R "$REPO" \
    --target "$COMMIT" --title "OmniEmu $VERSION" --notes-file "$NOTES" --latest

curl -fsSL --retry 5 --retry-all-errors "$FEED" | cmp - "$WORK/updates/appcast.xml" ||
    die "copies of OmniEmu do not see the new appcast.xml at $FEED"
echo "Published, and found at $FEED"

if [ -x "$SITE/scripts/update-release.sh" ]; then
    "$SITE/scripts/update-release.sh" ||
        die "$TAG is out, but the website does not offer it; run $SITE/scripts/update-release.sh"
else
    echo "warning: no website in $SITE, so it was not updated" >&2
fi
