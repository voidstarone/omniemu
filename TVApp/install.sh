#!/bin/bash
# Installs build/omniemu-tv.ipk on a rooted TV. Usage: install.sh <ssh key> <tv address>
set -euo pipefail
cd "$(dirname "$0")"
ssh -i "$1" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=8 "root@$2" '
  f=/tmp/omniemu-tv.ipk; cat > $f
  luna-send -n 40 -w 30000 luna://com.webos.appInstallService/dev/install \
    "{\"id\":\"com.omniemu.tv\",\"ipkUrl\":\"$f\",\"subscribe\":true}" > /tmp/omniemu-install.log 2>&1 < /dev/null &
  sender=$!
  for i in $(seq 60); do
    grep -q -E "\"state\": *\"installed\"|errorCode|FAIL|ailed" /tmp/omniemu-install.log && break
    kill -0 $sender 2>/dev/null || break
    sleep 0.5
  done
  kill $sender 2>/dev/null; tail -n 1 /tmp/omniemu-install.log | cut -c1-600
  rm -f $f; ls -l /media/developer/apps/usr/palm/applications/com.omniemu.tv' < build/omniemu-tv.ipk
