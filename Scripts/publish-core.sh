#!/bin/bash
# Publishes a build of any core that OmniEmu fetches, those from libretro too,
# without a new OmniEmu. Copies of OmniEmu that have the core fetch it within a day.
#
# Usage: Scripts/publish-core.sh <core> <package folder> [options]
#        --needs-app <version>  the first OmniEmu that can use the build
#        --title <title>        in place of that of the last build, or of the core's name
#        --dry-run              checks everything and publishes nothing
#
# The package folder holds <core>_libretro.zip, with the core and the folder
# "licenses" in it, its source as one or more .tar.gz files, and notes.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="voidstarone/omniemu"
NAME="${1:-}"
PACKAGE="${2:-}"
NEEDS_APP=""
TITLE=""
DRY_RUN=""

die() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '5,8p' "$0" | cut -c3- >&2; exit 64; }
[ $# -ge 2 ] || usage
shift 2
while [ $# -gt 0 ]; do
    case "$1" in
        --needs-app) [ $# -ge 2 ] || usage; NEEDS_APP="$2"; shift 2 ;;
        --title) [ $# -ge 2 ] || usage; TITLE="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        *) usage ;;
    esac
done

ZIP="$PACKAGE/${NAME}_libretro.zip"
NOTES="$PACKAGE/notes.md"
DISPLAY_NAME="$(python3 "$ROOT/Scripts/core-release/core_names.py" "$ROOT/Sources/OmniEmu/Emulators/LibretroCoreID.swift" "$NAME")"
[[ -z "$NEEDS_APP" || "$NEEDS_APP" =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "$NEEDS_APP is not a version of OmniEmu"
[ -f "$ZIP" ] || die "no $ZIP"
[ -f "$NOTES" ] || die "no $NOTES"
SOURCES=("$PACKAGE"/*.tar.gz)
[ -f "${SOURCES[0]}" ] || die "no source in $PACKAGE; the licenses ask for it"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/core"
unzip -q "$ZIP" -d "$WORK/core"
CORE="$WORK/core/${NAME}_libretro.dylib"
[ -f "$CORE" ] || die "no ${NAME}_libretro.dylib in the zip"
LIBRARIES="$WORK/core/${NAME}_libretro_libs"
[ -n "$(ls "$WORK/core/licenses" "$LIBRARIES/licenses" 2> /dev/null)" ] || die "no licenses in the zip"
lipo "$CORE" -verify_arch arm64 || die "the core is not for Apple silicon"
codesign --verify "$CORE" || die "the core is not signed; macOS would not load it"
find "$WORK/core" \( -iname '*.keys' -o -iname '*.pup' \) -print | grep . && die "the zip holds a console's keys or firmware"
status=0
LC_ALL=C grep -rlaE "/Users/[A-Za-z0-9._-]+/|$(id -un)@" "$WORK/core" --exclude-dir=licenses > "$WORK/private" || status=$?
[ "$status" -le 1 ] || die "could not check all files"
while IFS= read -r file; do
    if LC_ALL=C grep -aoE "/Users/[A-Za-z0-9._-]+/|$(id -un)@" "$file" | grep -v '^/Users/Shared/$' | sort -u | grep .; then
        die "${file#"$WORK/core/"} shows private paths; build it in /Users/Shared"
    fi
done < "$WORK/private"

LAST="$(gh api --paginate "repos/$REPO/git/matching-refs/tags/core-$NAME-" --jq '.[].ref' |
    sed -nE 's/.*-([0-9]+)$/\1/p' | sort -n | tail -1)"
BUILD=$((${LAST:-0} + 1))
if [ -n "$LAST" ]; then
    # The same zip again is a publication that stopped before the list.
    SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
    gh api "repos/$REPO/releases/tags/core-$NAME-$LAST" --jq '.assets[].digest // empty' | grep -q "$SHA" &&
        die "this is build $LAST, which is out; to offer it, run Scripts/list-core.sh $NAME $LAST"
    [ -n "$TITLE" ] || TITLE="$(gh api "repos/$REPO/releases/tags/core-$NAME-$LAST" --jq .name | sed -E 's/, build [0-9]+$//')"
fi
[ -n "$TITLE" ] || TITLE="Core: $DISPLAY_NAME"

echo "$TITLE, build $BUILD"
ls -l "$ZIP" "${SOURCES[@]}" | awk '{print "  " $5, $NF}'
if [ -n "$DRY_RUN" ]; then
    echo "All in order; nothing was published"
    exit 0
fi

COMMIT="$(git -C "$ROOT" ls-remote "https://github.com/$REPO.git" refs/heads/main | cut -f1)"
# Never the latest release: that is where OmniEmu looks for its own updates.
gh release create "core-$NAME-$BUILD" "$ZIP" "${SOURCES[@]}" -R "$REPO" --latest=false \
    --target "$COMMIT" --title "$TITLE, build $BUILD" --notes-file "$NOTES"

if [ -n "$NEEDS_APP" ]; then
    "$ROOT/Scripts/list-core.sh" "$NAME" "$BUILD" --needs-app "$NEEDS_APP"
else
    "$ROOT/Scripts/list-core.sh" "$NAME" "$BUILD"
fi
