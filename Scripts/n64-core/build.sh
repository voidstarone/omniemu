#!/bin/bash
# Builds the Nintendo 64 core into <work folder>/out. See README.md.
#
# Usage: Scripts/n64-core/build.sh <work folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/n64-core/build.sh <work folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1/out"
work="$(cd "$1" && pwd)"
commit=8623e490a8773fcb6c10f424cebbdb0ac44e88ea
source="$work/src"

if [ ! -d "$source" ]; then
    git init -q "$source"
    git -C "$source" fetch -q --depth 1 https://github.com/libretro/mupen64plus-libretro-nx.git "$commit"
    git -C "$source" checkout -q FETCH_HEAD
    git -C "$source" apply "$here/omniemu.patch"
fi

export MACOSX_DEPLOYMENT_TARGET=11.0
paks="$source/mupen64plus-core/src"
cc -std=gnu11 -Wall -I"$paks" -I"$paks/api" -I"$paks/../subprojects/md5" "$here/dualpak_test.c" \
    "$paks"/device/controllers/paks/{dualpak,rumblepak}.c -o "$work/dualpak_test"
"$work/dualpak_test"

# GLideN64 draws, under version 2 of the GPL and no other. What does not go with
# that is left out: Angrylion, whose license, MAME's old one, forbids commercial
# use, and paraLLEl's RSP, which holds a library under version 3 of the LGPL. Its
# RDP needs Vulkan, which OmniEmu's player does not have. The patch takes out the
# xBRZ filter, under version 3 of the GPL.
make -C "$source" platform=osx ARCH=arm64 HAVE_THR_AL=0 HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 -j"${JOBS:-8}" > "$work/build.log" 2>&1 || { tail -40 "$work/build.log" >&2; exit 1; }
cp "$source/mupen64plus_next_libretro.dylib" "$work/out/"
codesign -f -s - "$work/out/mupen64plus_next_libretro.dylib"
echo "Built: $work/out"
