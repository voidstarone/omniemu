#!/bin/bash
# Builds the Super Nintendo, Mega Drive and Mega CD core into
# <work folder>/out. See README.md.
#
# Usage: Scripts/ares-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/ares-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mkdir -p "$1"
work="$(cd "$1" && pwd)"
version=v148
ares_commit=0aafd85789215e84e1e43415c07d4c88461b7899
bsnes_commit=11fa5e7608b6cc887d900541feef38a5947a8c6f
target=13.4
jobs="${JOBS:-8}"
out="$work/out"

fetch() { # <folder> <address> <commit>
    [ "$(git -C "$1" rev-parse HEAD 2> /dev/null || true)" = "$3" ] && [ -d "$1/.git" ] && return
    rm -rf "$1"
    git init -q "$1"
    git -C "$1" fetch -q --depth 1 "$2" "$3"
    git -C "$1" checkout -q FETCH_HEAD
}
fetch "$work/ares" https://github.com/ares-emulator/ares.git "$ares_commit"
fetch "$work/bsnes" https://github.com/bsnes-emu/bsnes.git "$bsnes_commit"

# Only what changed is written, so that only that is built again.
rm -rf "$work/source"
git clone -q "$work/ares" "$work/source"
git -C "$work/source" apply "$here/ares.patch"
cp -R "$here/ares/" "$work/source/"
rsync -rc --delete --exclude .git "$work/source/" "$work/patched/"
rm -rf "$work/source"
git clone -q "$work/bsnes" "$work/source"
git -C "$work/source" apply "$here/bsnes.patch"
rsync -rc --delete --exclude .git "$work/source/" "$work/patched-bsnes/"
rm -rf "$work/source"

cmake -S "$here" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_OSX_DEPLOYMENT_TARGET=$target" \
    "-DARES=$work/patched" "-DBSNES=$work/patched-bsnes" "-DLIBRETRO=$root/Sources/CLibretro" "-DARES_VERSION=$version"
cmake --build "$work/build" --parallel "$jobs"

rm -rf "$out"
mkdir -p "$out/ares_libretro_libs/licenses"
cp "$work/build/ares_libretro.dylib" "$out/"
licenses="$out/ares_libretro_libs/licenses"
cp "$work/ares/LICENSE" "$licenses/ares.txt"
cp "$work/bsnes/LICENSE.txt" "$licenses/bsnes.txt"
cp "$work/ares/thirdparty/sljit/LICENSE" "$licenses/sljit.txt"
cp "$work/ares/thirdparty/libchdr/LICENSE.txt" "$licenses/libchdr.txt"
cp "$work/ares/thirdparty/libchdr/deps/lzma-25.01/LICENSE" "$licenses/lzma.txt"
cp "$root/LICENSE" "$licenses/GPL-3.0.txt"
sed -n '2,/\*\//p' "$work/ares/thirdparty/libchdr/deps/miniz-3.1.1/miniz.c" > "$licenses/miniz.txt"
# These come without their texts.
cp "$here/licenses/"*.txt "$licenses/"
strip -x "$out/ares_libretro.dylib"
install_name_tool -id @rpath/ares_libretro.dylib "$out/ares_libretro.dylib" 2> /dev/null || true
codesign -f -s - "$out/ares_libretro.dylib"
python3 "$here/check_firmware.py" "$work/ares" "$out/ares_libretro.dylib"
echo "Built: $out"
