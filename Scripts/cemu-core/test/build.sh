#!/bin/bash
# Builds the test player and the test program into a folder.
#
# Usage: Scripts/cemu-core/test/build.sh <folder>
# Needs a clang that knows PowerPC, which Xcode's does not: brew install llvm,
# or its path in PPC_CLANG.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: Scripts/cemu-core/test/build.sh <folder>" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
clang="${PPC_CLANG:-/opt/homebrew/opt/llvm/bin/clang}"
mkdir -p "$1"

clang++ -std=c++20 -O2 -Wall -Wextra -I"$root/Sources/CLibretro" "$here/frontend.cpp" -o "$1/frontend"
"$clang" -target powerpc-unknown-linux-gnu -mcpu=750 -O1 -Wall -Wextra -ffreestanding -fno-pic \
    -fno-stack-protector -fno-asynchronous-unwind-tables -c "$here/pattern.c" -o "$1/pattern.o"
python3 "$here/make_rpx.py" "$1/pattern.o" "$1/pattern.rpx"
rm "$1/pattern.o"
