#!/bin/bash
# Archives a release of OmniEmu, which finds its updates by itself, where Xcode
# keeps its archives. Scripts/package-release.sh then signs and notarizes it,
# and Scripts/publish-release.sh puts it on GitHub, where OmniEmu looks for
# updates: in the file appcast.xml of the release marked as the latest.
#
# The build number is the number of commits: updates go by it, so every
# release needs at least one commit more than the one before.
#
# Usage: Scripts/release.sh <version>, for example Scripts/release.sh 1.1
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FEED="https://github.com/voidstarone/omniemu/releases/latest/download/appcast.xml"
VERSION="${1:-}"

if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
    echo "usage: Scripts/release.sh <version>, for example 1.1" >&2
    exit 1
fi
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
    echo "error: commit your changes first; the build number counts commits" >&2
    exit 1
fi

BUILD="$(git -C "$ROOT" rev-list --count HEAD)"
ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/OmniEmu $VERSION ($BUILD).xcarchive"

xcodebuild -project "$ROOT/OmniEmu.xcodeproj" -scheme OmniEmu \
    -configuration Release \
    -derivedDataPath "$ROOT/.build/release" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD" \
    OMNIEMU_UPDATE_FEED="$FEED" \
    OMNIEMU_BUILD_KIND= \
    OMNIEMU_GUN_BUILD= \
    archive -quiet

if ! "$ROOT/Scripts/check-bundle.sh" "$ARCHIVE"; then
    echo "error: do not release $ARCHIVE" >&2
    exit 1
fi

echo "Archived: $ARCHIVE"
echo "Next: Scripts/package-release.sh \"$ARCHIVE\""
