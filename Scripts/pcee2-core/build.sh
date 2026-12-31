#!/bin/bash
# Builds the PlayStation 2 core into <work folder>/out. See README.md.
#
# Usage: Scripts/pcee2-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/pcee2-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1/work"
work="$(cd "$1" && pwd)"
commit=2724c75bbb64f495753d163339048d716c07a8d2
source="$work/src"
libraries="$work/deps"
jobs="${JOBS:-8}"

if [ ! -d "$source" ]; then
    git init -q "$source"
    git -C "$source" fetch -q --depth 1 https://github.com/WizzardSK/pcee2-libretro.git "$commit"
    git -C "$source" checkout -q FETCH_HEAD
    git -C "$source" submodule update --init --recursive --depth 1 --jobs 8
    git -C "$source" apply "$here/omniemu.patch" "$here/camera.patch"
fi

if [ ! -f "$libraries/lib/libshaderc_combined.a" ]; then
    (cd "$work/work" && OSX_ARCH=arm64 bash "$source/pcee2-libretro/scripts/build-deps-macos.sh" "$libraries")
fi

cmake -S "$source" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 "-DCMAKE_PREFIX_PATH=$libraries" \
    -DDISABLE_ADVANCE_SIMD=ON -DLTO_PCSX2_CORE=ON -DENABLE_QT_UI=OFF -DENABLE_TESTS=OFF -DENABLE_LIBRETRO=ON \
    -DSHADERC_STATIC=ON "-DSHADERC_LIBRARY=$libraries/lib/libshaderc_combined.a"
cmake --build "$work/build" --target pcee2_libretro --parallel "$jobs"

mkdir -p "$work/out"
cp "$work/build/bin/pcee2_libretro.dylib" "$work/out/"
codesign -f -s - "$work/out/pcee2_libretro.dylib"
echo "Built: $work/out"
