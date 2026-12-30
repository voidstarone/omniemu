#!/bin/bash
# Builds the Wii U core into <work folder>/out. See README.md.
#
# Usage: Scripts/cemu-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/cemu-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mkdir -p "$1"
work="$(cd "$1" && pwd)"
commit=f1e764eabd1c14e367659ba1fae3b03383105ed2
target=13.4
jobs="${JOBS:-8}"
source="$work/cemu"
build="$work/build"
out="$work/out"
libraries="$out/cemu_libretro_libs"
export VCPKG_MAX_CONCURRENCY="$jobs"

if [ ! -f "$work/patched" ]; then
    rm -rf "$source"
    git init -q "$source"
    git -C "$source" fetch -q --depth 1 https://github.com/cemu-project/Cemu.git "$commit"
    git -C "$source" checkout -q FETCH_HEAD
    git -C "$source" submodule update --init --recursive --jobs "$jobs"
    # Before the patch, which is made for a source without them.
    python3 "$root/Scripts/core-keys/console_keys.py" remove "$here/console-keys.txt" "$source" "$work/console-keys.json"
    git -C "$source" apply "$here/omniemu.patch"
    # Cemu writes a sample disc key to the user's key file. It is taken out
    # here and not by the patch, which would hold the key itself.
    keys="$source/src/Cafe/Filesystem/FST/KeyCache.cpp"
    sed -i '' '/# example key (can be deleted)/d' "$keys"
    ! grep -Eq '[0-9A-Fa-f]{32}' "$keys" || { echo "a key is left in $keys" >&2; exit 1; }
    touch "$work/patched"
fi
cp -R "$here/cemu/" "$source/"

# Without the parts the player takes the place of: windows, pads and sound.
cmake -S "$source" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DVCPKG_OVERLAY_TRIPLETS="$here/triplets" \
    -DVCPKG_TARGET_TRIPLET=arm64-osx -DVCPKG_HOST_TRIPLET=arm64-osx \
    -DENABLE_OMNIEMU=ON -DENABLE_WXWIDGETS=OFF -DENABLE_VULKAN=OFF -DENABLE_OPENGL=OFF \
    -DENABLE_SDL=OFF -DENABLE_CUBEB=OFF -DENABLE_HIDAPI=OFF -DENABLE_LIBUSB=OFF \
    -DENABLE_DISCORD_RPC=OFF
cmake --build "$build" --target CemuBin --parallel "$jobs"

rm -rf "$out"
mkdir -p "$libraries/licenses"
cp "$source/bin/Cemu_release" "$libraries/cemu"
cp -R "$source/bin/gameProfiles" "$source/bin/resources" "$libraries/"

cp "$source/LICENSE.txt" "$libraries/licenses/Cemu.txt"
for notice in "$build"/vcpkg_installed/arm64-osx/share/*/copyright; do
    name="$(basename "$(dirname "$notice")")"
    case "$name" in
        boost-headers) name=boost ;;
        boost-* | vcpkg-*) continue ;; # Boost's parts share one licence
    esac
    cp "$notice" "$libraries/licenses/$name.txt"
done
for dependency in ZArchive ih264d imgui metal-cpp xbyak_aarch64; do
    cat "$source/dependencies/$dependency/"{LICENSE,NOTICE}* > "$libraries/licenses/$dependency.txt" 2> /dev/null || true
    [ -s "$libraries/licenses/$dependency.txt" ] || { echo "no licence for $dependency" >&2; exit 1; }
done

clang++ -std=c++20 -O2 -Wall -Wextra -arch arm64 "-mmacosx-version-min=$target" \
    -dynamiclib -fvisibility=hidden -DCEMU_VERSION="\"${commit:0:7}\"" \
    -install_name @rpath/cemu_libretro.dylib \
    -I"$root/Sources/CLibretro" -I"$here/cemu/src/gui" \
    "$here/core/cemu_libretro.cpp" -o "$out/cemu_libretro.dylib"
strip -x "$libraries/cemu"
python3 "$root/Scripts/core-keys/console_keys.py" check "$work/console-keys.json" "$out"
codesign -f -s - "$libraries/cemu" "$out/cemu_libretro.dylib"
echo "Built: $out"
