#!/bin/bash
# Fails when an app holds an emulator core, or a console's keys, firmware or
# games. OmniEmu ships none of these; users bring or download their own.
#
#   Scripts/check-bundle.sh [--private] <app or archive>
#
# An app for others must not know FinalBurn Neo either, whose license does not
# go with asking for donations. --private allows that, and nothing else.
#
# Scripts/private-names.txt, which is in no repository, can name more that must
# stay on this Mac, one to a line: a pattern for file names when it has a *,
# else text inside files. --private does not lift these.
#
# Every build runs it, and Scripts/release.sh runs it on the finished archive.
set -euo pipefail

is_private=
if [ "${1:-}" = --private ]; then is_private=1; shift; fi
[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: Scripts/check-bundle.sh [--private] <app or archive>" >&2; exit 64; }

names=(-iname '*_libretro*' -o -iname '*.keys' -o -iname '*.pup')
texts=()
private_names="$(dirname "$0")/private-names.txt"
if [ -f "$private_names" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            '') ;;
            *'*'*) names+=(-o -iname "$line") ;;
            *) texts+=(-e "$line") ;;
        esac
    done < "$private_names"
fi

by_name="$(find "$1" \( "${names[@]}" \) -print)"
# grep fails when it finds nothing, and also when it cannot read a file.
containing() {
    local status=0
    LC_ALL=C grep -rlaF "$@" || status=$?
    [ "$status" -le 1 ] || { echo "error: could not check all files" >&2; return 1; }
}
# Test bundles, which are in no release, may mention them.
by_text=
[ ${#texts[@]} -eq 0 ] || by_text="$(containing --exclude-dir='*.xctest' "${texts[@]}" "$1")"
by_license=
[ -n "$is_private" ] || by_license="$(containing -e 'finalburnneo/FBNeo' "$1")"

found="$(printf '%s\n' "$by_name" "$by_text" "$by_license" | sed '/^$/d' | sort -u)"
[ -z "$found" ] && exit 0
printf '%s\n' "$found" | sed 's/^/error: must not be in the app: /' >&2
exit 1
