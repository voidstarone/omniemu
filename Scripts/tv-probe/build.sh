#!/bin/bash
# Builds build/tvprobe.ipk. Usage: build.sh <folder of webosbrew's tv-native-apis>
set -euo pipefail
apis=$(cd "${1:?folder of webosbrew tv-native-apis}" && pwd)
cd "$(dirname "$0")"
id=com.omniemu.tvprobe
app=build/data/usr/palm/applications/$id
rm -rf build/data build/control; mkdir -p "$app" build/control build/include
ln -sfn "$(brew --prefix)/include/SDL2" build/include/SDL2

# webOS 9 programs are 32-bit ARM with the soft-float calling convention.
zig cc -target arm-linux-gnueabi.2.28 -mcpu=cortex_a55 -std=gnu11 -O2 -Wall -Wextra \
  -Ibuild/include -isystem "$apis/libndl-media/include" src/*.c -o "$app/tvprobe" -ldl -lpthread

[ -d build/clips ] || python3 make-clips.py build/clips
cp -R build/clips "$app/clips"
ffmpeg -v error -y -f lavfi -i color=white:s=80x80 -frames:v 1 "$app/icon.png"
cat > "$app/appinfo.json" <<JSON
{"id":"$id","version":"0.0.1","vendor":"OmniEmu","type":"native","main":"tvprobe","title":"TV probe","icon":"icon.png"}
JSON
printf 'Package: %s\nVersion: 0.0.1\nSection: misc\nPriority: optional\nArchitecture: arm\nMaintainer: OmniEmu\nDescription: TV delay test\n' "$id" > build/control/control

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
(b/"tvprobe.ipk").write_bytes(out)
PY
ls -l build/tvprobe.ipk
