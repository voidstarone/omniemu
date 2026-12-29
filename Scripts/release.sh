#!/bin/bash
# Archives a release of Mamer, which finds its updates by itself, where Xcode
# keeps its archives. The website's scripts/stage-release.sh then signs,
# notarizes and publishes it.
#
# The build number is the number of commits: updates go by it, so every
# release needs at least one commit more than the one before.
#
# Usage: Scripts/release.sh <version>, for example Scripts/release.sh 1.1
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FEED="https://mamer.ratbum.com/appcast.xml"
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
ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/Mamer $VERSION ($BUILD).xcarchive"

xcodebuild -project "$ROOT/Mamer.xcodeproj" -scheme Mamer \
    -configuration Release \
    -derivedDataPath "$ROOT/.build/release" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD" \
    MAMER_UPDATE_FEED="$FEED" \
    archive -quiet

if ! "$ROOT/Scripts/check-bundle.sh" "$ARCHIVE"; then
    echo "error: do not release $ARCHIVE" >&2
    exit 1
fi

echo "Archived: $ARCHIVE"
echo "Next, in the website's folder: scripts/stage-release.sh, then ./deploy.sh"
