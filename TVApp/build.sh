#!/bin/bash
# Builds build/omniemu-tv.ipk. Usage: build.sh <folder of github.com/webosbrew/tv-native-apis>
set -euo pipefail
apis=$(cd "${1:?folder of webosbrew tv-native-apis}" && pwd)
cd "$(dirname "$0")"
id=com.omniemu.tv
version=0.3.0 # the TV keeps the old icon until this changes
app=build/data/usr/palm/applications/$id
rm -rf build/data build/control; mkdir -p "$app" build/control build/include
ln -sfn "$(brew --prefix)/include/SDL2" build/include/SDL2
# webOS 9 programs are 32-bit ARM with the soft-float calling convention.
zig cc -target arm-linux-gnueabi.2.28 -mcpu=cortex_a55 -std=gnu11 -O2 -Wall -Wextra \
  -Ibuild/include -isystem "$apis/libndl-media/include" src/*.c -o "$app/omniemu-tv" -ldl -lpthread -lm
cp icon80.png icon160.png icon640.png "$app"
cat > "$app/appinfo.json" <<JSON
{"id":"$id","version":"$version","vendor":"OmniEmu","type":"native","main":"omniemu-tv","title":"OmniEmu","icon":"icon80.png","largeIcon":"icon160.png","extraLargeIcon":"icon640.png","iconColor":"#e2d8b9"}
JSON
printf 'Package: %s\nVersion: %s\nSection: games\nPriority: optional\nArchitecture: arm\nMaintainer: OmniEmu\nDescription: Shows games from OmniEmu\n' "$id" "$version" > build/control/control
export COPYFILE_DISABLE=1
pack=(--format ustar --no-xattrs --uid 0 --gid 0 --uname root --gname root)
tar "${pack[@]}" -C build/control -czf build/control.tar.gz ./control
tar "${pack[@]}" -C build/data -czf build/data.tar.gz ./usr
python3 - <<'PY'
import pathlib
b = pathlib.Path("build"); out = b"!<arch>\n"
for name, data in (("debian-binary", b"2.0\n"), ("control.tar.gz", (b/"control.tar.gz").read_bytes()),
                   ("data.tar.gz", (b/"data.tar.gz").read_bytes())):
    out += f"{name:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(data):<10}`\n".encode() + data + b"\n" * (len(data) % 2)
(b/"omniemu-tv.ipk").write_bytes(out)
PY
ls -l build/omniemu-tv.ipk
