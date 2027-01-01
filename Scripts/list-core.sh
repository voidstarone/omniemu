#!/bin/bash
# Offers a published build of a core to every copy of OmniEmu, by adding it to
# the signed list they read once a day. Scripts/publish-core.sh runs this; by
# itself it finishes a publication that stopped halfway.
#
# Usage: Scripts/list-core.sh <core> <build> [--needs-app <version>] [--dry-run]
#
# A build cannot be taken back: to undo one, publish the old core as a new build.
# With --dry-run the signed list is only written to dist/cores.json.
# OMNIEMU_KEY_FILE names a file with the signing key, if not the keychain's.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="voidstarone/omniemu"
DOWNLOADS="https://github.com/$REPO/releases/download"
NAME="${1:-}"
BUILD="${2:-}"
NEEDS_APP=""
DRY_RUN=""

die() { echo "error: $*" >&2; exit 1; }
usage() { echo "usage: Scripts/list-core.sh <core> <build> [--needs-app <version>] [--dry-run]" >&2; exit 64; }
[ $# -ge 2 ] || usage
shift 2
while [ $# -gt 0 ]; do
    case "$1" in
        --needs-app) [ $# -ge 2 ] || usage; NEEDS_APP="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        *) usage ;;
    esac
done
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || usage
python3 "$ROOT/Scripts/core-release/core_names.py" "$ROOT/Sources/OmniEmu/Emulators/LibretroCoreID.swift" "$NAME" > /dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
list() { python3 "$ROOT/Scripts/core-release/core_list.py" "$@"; }
sign() {
    if [ -n "${OMNIEMU_KEY_FILE:-}" ]; then
        "$ROOT/Vendor/Sparkle/bin/sign_update" --ed-key-file "$OMNIEMU_KEY_FILE" "$@"
    else
        "$ROOT/Vendor/Sparkle/bin/sign_update" --account com.tlee.OmniEmu "$@"
    fi
}

# The checksum is of what users get, not of a file on this Mac.
curl -fsSL --retry 5 --retry-all-errors -o "$WORK/core.zip" "$DOWNLOADS/core-$NAME-$BUILD/${NAME}_libretro.zip" ||
    die "core-$NAME-$BUILD is not on GitHub"
SHA="$(shasum -a 256 "$WORK/core.zip" | cut -d' ' -f1)"
SIZE="$(stat -f %z "$WORK/core.zip")"
unzip -q "$WORK/core.zip" -d "$WORK/core"
NEEDS_MACOS="$(vtool -show-build "$WORK/core/${NAME}_libretro.dylib" | awk '$1 == "minos" { print $2; exit }')"
[ -n "$NEEDS_MACOS" ] || die "cannot tell which macOS the core needs"
OPTIONS=(--needs-macos "$NEEDS_MACOS")
[ -z "$NEEDS_APP" ] || OPTIONS+=(--needs-app "$NEEDS_APP")
[ ! -d "$WORK/core/${NAME}_libretro_libs" ] || OPTIONS+=(--libraries)

# Starting afresh by mistake would drop every other core from the list.
HAS_LIST=""
if gh api "repos/$REPO/releases/tags/cores" --jq .tag_name > "$WORK/tag" 2> "$WORK/error"; then
    HAS_LIST=1
    curl -fsSL --retry 5 --retry-all-errors -o "$WORK/old.json" "$DOWNLOADS/cores/cores.json" ||
        die "the release named cores holds no cores.json; put back the last one, from dist/cores.json"
    OLD_SIGNATURE="$(list open "$WORK/old.json" "$WORK/list.json")"
    sign --verify "$WORK/list.json" "$OLD_SIGNATURE" || die "the published list is not signed with our key"
elif ! grep -q "HTTP 404" "$WORK/error"; then
    cat "$WORK/error" >&2
    die "cannot tell whether there is a list yet"
fi

list add "$WORK/list.json" "$NAME" "$BUILD" "$SHA" "$SIZE" "${OPTIONS[@]}"
SIGNATURE="$(sign -p "$WORK/list.json")"
mkdir -p "$ROOT/dist"
list seal "$WORK/list.json" "$SIGNATURE" "$ROOT/dist/cores.json"
cat "$WORK/list.json"; echo

if [ -n "$DRY_RUN" ]; then
    echo "Not published: $ROOT/dist/cores.json"
    exit 0
fi

if [ -n "$HAS_LIST" ]; then
    gh release upload cores "$ROOT/dist/cores.json" -R "$REPO" --clobber
else
    COMMIT="$(git -C "$ROOT" ls-remote "https://github.com/$REPO.git" refs/heads/main | cut -f1)"
    gh release create cores "$ROOT/dist/cores.json" -R "$REPO" --latest=false --target "$COMMIT" \
        --title "List of cores" --notes "Copies of OmniEmu read this signed list to find new builds of the cores. Do not delete it."
fi

for _ in 1 2 3 4 5 6; do
    if curl -fsSL "$DOWNLOADS/cores/cores.json" 2> /dev/null | cmp -s - "$ROOT/dist/cores.json"; then
        echo "Build $BUILD of $NAME is on its way to every copy of OmniEmu that can use it"
        exit 0
    fi
    sleep 5
done
die "copies of OmniEmu do not see the new list yet; run this again in a minute"
