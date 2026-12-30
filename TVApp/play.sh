#!/bin/bash
# Plays a game on the TV: opens the app there, then the player here, without a window.
# Usage: play.sh <ssh key> <tv address> <OmniEmuPlayer> <its options>...
set -euo pipefail
key=$1 tv=$2 player=$3; shift 3
ssh -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=8 "root@$tv" \
  'luna-send -n 1 luna://com.webos.applicationManager/launch "{\"id\":\"com.omniemu.tv\"}" </dev/null'
exec "$player" --stream "$tv" "$@"
