#!/usr/bin/env python3
"""Keeps consoles' secret keys out of the cores built here.

    console_keys.py remove <list> <checkout> <record>
    console_keys.py check <record> <file or folder>...

`remove` replaces the keys that <list> names with zeros in a fresh checkout and
notes what they were in <record>, which stays in the work folder. `check` fails
if any of them is in what was built. Each line of a list has a file and either
the name of a byte array or, in quotes, the text right before a string.
"""
import json
import re
import sys
from pathlib import Path


def fail(message):
    sys.exit(f"error: {message}")


def without_array(source, name):
    """The source with every array of that name zeroed, and what was in them."""
    found = []

    def zeroed(match):
        values = re.findall(r"0[xX][0-9A-Fa-f]{1,2}\b", match[2])
        found.append(bytes(int(value, 16) for value in values))
        return match[1] + ", ".join(["0x00"] * len(values)) + match[3]

    pattern = r"(\b" + re.escape(name) + r"\s*(?:\[[^\]]*\]\s*)+=\s*\{)([^{}]*)(\})"
    return re.sub(pattern, zeroed, source), found


def without_text(source, before):
    found = []

    def zeroed(match):
        found.append(match[2].encode())
        return match[1] + "0" * len(match[2]) + match[3]

    return re.sub("(" + re.escape(before) + r'\s*")([^"\\]+)(")', zeroed, source), found


def remove(names, checkout, record):
    removed = []
    for line in Path(names).read_text().splitlines():
        line = line.split("#")[0].strip()
        if not line:
            continue
        file, name = line.split(maxsplit=1)
        path = Path(checkout, file)
        source = path.read_text()
        if name.startswith("'"):
            source, found = without_text(source, name.strip("'"))
        else:
            source, found = without_array(source, name)
        # Upstream moved it, so it may still be there under another name.
        if not found or any(len(key) < 14 for key in found):
            fail(f"no key {name} in {file}")
        if any(set(key) <= {0} for key in found):
            fail(f"{name} in {file} was removed before; start from a fresh checkout")
        path.write_text(source)
        removed += [key.hex() for key in found]
    Path(record).write_text(json.dumps(sorted(set(removed))))
    print(f"Removed {len(set(removed))} keys")


def check(record, places):
    keys = [bytes.fromhex(key) for key in json.loads(Path(record).read_text())]
    if not keys:
        fail("the record names no keys")
    # Compilers may load a key in halves, and tables hold several.
    pieces = {key[start:start + 8] for key in keys for start in range(0, len(key) - 7, 8)}
    files = [
        file for place in map(Path, places)
        for file in ([place] if place.is_file() else sorted(place.rglob("*"))) if file.is_file()
    ]
    if not files:
        fail("nothing to check")
    for file in files:
        data = file.read_bytes()
        text = data.lower()
        if any(piece in data for piece in pieces) or any(key.hex().encode() in text for key in keys):
            fail(f"a console's key is in {file}")
    print(f"No console keys in {len(files)} files")


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["remove", names, checkout, record]:
            remove(names, checkout, record)
        case ["check", record, *places] if places:
            check(record, places)
        case _:
            print(__doc__, file=sys.stderr)
            sys.exit(64)
