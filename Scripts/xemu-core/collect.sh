#!/bin/bash
# Copies the core built in $1 (an xemu-libretro checkout) and the libraries it
# needs to the folder $2, pointing them at each other. $3 is the machine it was
# built for: chihiro, the default, or xbox.
set -euo pipefail
checkout=$(cd "$1" && pwd)
mkdir -p "$2"
cd "$2"
case "${3:-chihiro}" in
    chihiro) stem=xemu_chihiro_libretro ;;
    xbox) stem=xemu_libretro ;;
    *) echo "unknown machine: $3" >&2; exit 1 ;;
esac
libs=${stem}_libs
source=$checkout/macos-libs/arm64/opt/local/lib
mkdir -p "$libs"
cp "$checkout/build/$stem.dylib" .
strip -x "$stem.dylib"
todo=$stem.dylib
while [ -n "$todo" ]; do
    next=""
    for file in $todo; do
        for dependency in $(otool -L "$file" | awk 'NR>1 && $1 ~ /^\/opt\/local\// {print $1}'); do
            name=$(basename "$dependency")
            if [ ! -f "$libs/$name" ]; then
                cp -L "$source/$name" "$libs/$name"
                chmod u+w "$libs/$name"
                install_name_tool -id "@loader_path/$name" "$libs/$name"
                next="$next $libs/$name"
            fi
            if [ "$file" = "$stem.dylib" ]; then target=$libs/$name; else target=$name; fi
            install_name_tool -change "$dependency" "@loader_path/$target" "$file"
        done
    done
    todo=$next
done
# Homebrew's libraries are made for the macOS of the Mac they are on.
if otool -L "$stem.dylib" "$libs"/*.dylib | grep -E '^[[:space:]]+/(opt|usr/local)/'; then
    echo "the core needs libraries that other Macs do not have" >&2
    exit 1
fi
codesign -f -s - "$libs"/*.dylib "$stem.dylib"
