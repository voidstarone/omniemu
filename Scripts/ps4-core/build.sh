#!/bin/bash
# Builds the PlayStation 4 core into <work folder>/out. See README.md.
#
# Usage: Scripts/ps4-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/ps4-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mkdir -p "$1"
work="$(cd "$1" && pwd)"
version=0.22.0
source="$work/shadPS4"
driver="$work/driver"
out="$work/out"
libraries="$out/shadps4_libretro_libs"

if [ ! -d "$source" ]; then
    git clone --depth 1 --branch "v.$version" https://github.com/shadps4-emu/shadPS4.git "$source"
    git -C "$source" submodule update --init --recursive --depth 1 --jobs 8
    git -C "$source" apply "$here/omniemu.patch"
fi
cp -R "$here/shadps4/" "$source/"

if [ ! -d "$driver" ]; then
    curl -fL --create-dirs -o "$work/release.zip" \
        "https://github.com/shadps4-emu/shadPS4/releases/download/v.$version/shadps4-macos-sdl-$version.zip"
    unzip -q "$work/release.zip" libvulkan.dylib libvulkan_kosmickrisp.dylib kosmickrisp_mesa_icd.json -d "$driver"
fi

cmake -S "$source" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_BUILD_RPATH=@executable_path \
    -DENABLE_SYSTEM_VULKAN=ON -DENABLE_DISCORD_RPC=OFF -DENABLE_UPDATER=OFF
cmake --build "$work/build" --target shadps4

mkdir -p "$libraries"
cp "$work/build/shadps4" "$driver"/* "$libraries/"
clang++ -std=c++20 -O2 -Wall -Wextra -arch arm64 -mmacosx-version-min=26.0 \
    -dynamiclib -fvisibility=hidden -DSHADPS4_VERSION="\"$version\"" \
    -I"$root/Sources/CLibretro" -I"$here/shadps4/src" \
    "$here/core/shadps4_libretro.cpp" -o "$out/shadps4_libretro.dylib"
codesign -f -s - "$libraries"/*.dylib "$libraries/shadps4" "$out/shadps4_libretro.dylib"
echo "Built: $out"
