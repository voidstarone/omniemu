#!/bin/bash
# Tests the parts that do not need a TV.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p build
clang -std=gnu11 -g -Wall -Wextra -fsanitize=address,undefined -Isrc tests/tests.c src/packet.c src/assembler.c src/sound_buffer.c src/gun.c src/library.c src/browser.c src/box.c src/turn.c src/gun_choice.c src/macs.c src/http.c src/keys.c src/game_menu.c src/pads.c -o build/tests
build/tests
