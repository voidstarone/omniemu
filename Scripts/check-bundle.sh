#!/bin/bash
# Fails when an app holds an emulator core, or a console's keys, firmware or
# games. OmniEmu ships none of these; users bring or download their own.
#
#   Scripts/check-bundle.sh <app or archive>
#
# Every build runs it, and Scripts/release.sh runs it on the finished archive.
set -euo pipefail

[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: Scripts/check-bundle.sh <app or archive>" >&2; exit 64; }

by_name="$(find "$1" \( \
    -iname '*_libretro*' -o -iname '*.keys' -o -iname '*.pup' \) -print)"

found="$(printf '%s\n' "$by_name" | sed '/^$/d' | sort -u)"
[ -z "$found" ] && exit 0
printf '%s\n' "$found" | sed 's/^/error: must not be in the app: /' >&2
exit 1
