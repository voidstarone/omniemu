#!/bin/bash
# Builds the Xbox 360 core into <work folder>/out. See README.md.
#
# Usage: Scripts/xbox360-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/xbox360-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mkdir -p "$1"
work="$(cd "$1" && pwd)"
commit=8e42b91a16a051daeaab18fbc66697032032cdfd
version=1.5
target=15.0
jobs="${JOBS:-8}"
source="$work/macXenos"
out="$work/out"
libraries="$out/macxenos_libretro_libs"
dxilconv="$source/third_party/DirectXShaderCompiler/build_dxilconv_macos/lib"
converter="$source/third_party/metal-shader-converter"

if [ ! -e "$source/.omniemu-patched" ]; then
    git init -q "$source"
    git -C "$source" fetch --depth 1 https://github.com/bourbonicfisky/macXenos.git "$commit"
    git -C "$source" checkout -q --force "$commit"
    git -C "$source" submodule update --init --recursive --depth 1 --jobs "$jobs"
    # Before the patch, which is made for a source without them.
    python3 "$root/Scripts/core-keys/console_keys.py" remove "$here/console-keys.txt" "$source" "$work/console-keys.json"
    git -C "$source" apply "$here/omniemu.patch"
    touch "$source/.omniemu-patched"
fi
cp -Rp "$here/macxenos/" "$source/"

# The one library that comes as a binary: Apple has to have signed it.
codesign --verify -R="anchor apple" "$converter/lib/libmetalirconverter.dylib"

cmake -S "$source" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$target" \
    -DCMAKE_C_FLAGS="-ffile-prefix-map=$work/=" -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$work/="
cmake --build "$work/build" --target xenia-omniemu -j "$jobs"

mkdir -p "$libraries/licenses"
cp "$work/build/bin/macOS/macxenos" "$libraries/"
cp "$dxilconv/libdxilconv.dylib" "$libraries/"
# Apple's converter is linked against but left out: the user brings it.
cp -R "$source/docs/game_configs" "$source/docs/game_patches" "$libraries/"
cp "$source/LICENSE" "$libraries/licenses/macXenos.txt"
python3 "$source/tools/build/collect_licenses.py" --out "$work/licenses.json"
python3 - "$work/licenses.json" >"$libraries/licenses/third-party.txt" <<'END'
import json, sys
# Not in the core. All but the first are in macXenos's own app.
left_out = {"Metal Shader Converter", "SDL3", "Sparkle", "Discord RPC", "React", "Michroma (font)", "Selawik (font)"}
for part in json.load(open(sys.argv[1], encoding="utf-8"))["components"]:
    if part["name"] not in left_out:
        print("=" * 78, part["name"] + ": " + part["license"], part["url"], "", part["text"], "", sep="\n")
END
# Nothing in the core may point back at this Mac.
if otool -l "$libraries/macxenos" | grep -qF "$dxilconv"; then
    install_name_tool -delete_rpath "$dxilconv" "$libraries/macxenos"
fi
strip -x "$libraries/macxenos" "$libraries/libdxilconv.dylib"

clang++ -std=c++20 -O2 -Wall -Wextra -arch arm64 -mmacosx-version-min="$target" \
    -dynamiclib -install_name @rpath/macxenos_libretro.dylib -fvisibility=hidden \
    -DMACXENOS_VERSION="\"$version\"" \
    -I"$root/Sources/CLibretro" -I"$here/macxenos/src" \
    "$here/core/macxenos_libretro.cpp" -framework CoreFoundation -framework Security \
    -o "$out/macxenos_libretro.dylib"
[ ! -e "$libraries/libmetalirconverter.dylib" ] || { echo "Apple's converter must not be in the core" >&2; exit 1; }
python3 "$root/Scripts/core-keys/console_keys.py" check "$work/console-keys.json" "$out"
if grep -rlF "$work" "$out"; then
    echo "these files name the work folder" >&2
    exit 1
fi
codesign -f -s - "$libraries/libdxilconv.dylib" "$out/macxenos_libretro.dylib"
codesign -f -s - --entitlements "$here/macxenos.entitlements" "$libraries/macxenos"
echo "Built: $out"
