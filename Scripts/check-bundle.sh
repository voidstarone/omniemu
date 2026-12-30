#!/bin/bash
# Fails when an app holds an emulator core, or a console's keys, firmware or
# games. OmniEmu ships none of these; users bring or download their own.
#
#   Scripts/check-bundle.sh [--private] <app or archive>
#
# An app for others must not know FinalBurn Neo either, whose license does not
# go with asking for donations. --private allows that, and nothing else.
#
# Every build runs it, and Scripts/release.sh runs it on the finished archive.
set -euo pipefail

is_private=
if [ "${1:-}" = --private ]; then is_private=1; shift; fi
[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: Scripts/check-bundle.sh [--private] <app or archive>" >&2; exit 64; }

by_name="$(find "$1" \( \
    -iname '*_libretro*' -o -iname '*.keys' -o -iname '*.pup' \) -print)"
# grep fails when it finds nothing, and also when it cannot read a file.
containing() {
    local status=0
    LC_ALL=C grep -rlaF "$@" || status=$?
    [ "$status" -le 1 ] || { echo "error: could not check all files" >&2; return 1; }
}
by_license=
[ -n "$is_private" ] || by_license="$(containing -e 'finalburnneo/FBNeo' "$1")"

found="$(printf '%s\n' "$by_name" "$by_license" | sed '/^$/d' | sort -u)"
[ -z "$found" ] && exit 0
printf '%s\n' "$found" | sed 's/^/error: must not be in the app: /' >&2
exit 1
