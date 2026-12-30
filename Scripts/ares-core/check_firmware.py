#!/usr/bin/env python3
# SPDX-FileCopyrightText: Copyright 2026 Tom Lee
# SPDX-License-Identifier: GPL-3.0-only
"""Makes sure that no program or data from a console or chip is in the core.

    check_firmware.py <ares checkout> <file>...

ares comes with many of them. This looks for any 32 bytes in a row of one.
"""
import sys
from pathlib import Path

LENGTH = 32
# The 64 bytes the Super Nintendo's sound chip starts with, without which no
# emulator of it runs.
ALLOWED = {"ipl.rom"}
# 0x8000 / n, which some chips keep as a table and compilers make one of.
RECIPROCALS = b"".join((0x8000 // n).to_bytes(2, "little") for n in range(1, 1024))


def pieces(data):
    return (data[i:i + LENGTH] for i in range(len(data) - LENGTH + 1))


def tells_something(piece):
    """Padding and simple patterns are everywhere."""
    return len(set(piece)) >= 12


def main():
    checkout, *files = sys.argv[1:]
    dumps = [path for path in Path(checkout, "mia/Firmware").rglob("*.rom") if path.name not in ALLOWED]
    if not dumps:
        sys.exit("error: ares has no firmware to look for")
    known = {}
    for path in dumps:
        for place, piece in enumerate(pieces(path.read_bytes())):
            if tells_something(piece):
                known.setdefault(piece, (path.name, place))
    for piece in pieces(RECIPROCALS):
        known.pop(piece, None)
    found = {}
    for name in files:
        data = Path(name).read_bytes()
        for place, piece in enumerate(pieces(data)):
            if piece in known:
                dump, where = known[piece]
                found.setdefault((name, dump), []).append((place, where))
    for (name, dump), places in found.items():
        print(f"error: {name} holds {len(places) + LENGTH - 1} bytes or more of {dump}, "
              f"from {places[0][0]:#x} (there {places[0][1]:#x})", file=sys.stderr)
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
