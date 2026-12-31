#!/usr/bin/env python3
"""Brings the compatibility tables in OmniEmu's resources up to date.

Emulators whose makers or users rate single games publish those ratings. This
fetches them and writes one table per emulator, compatibility-<id>.tsv, with a
line per game: its code (a disc serial, title id or MAME set name; may be
empty), its title (may be empty) and its rating from 5 (perfect) to 1 (does not
work). OmniEmu reads the tables only, so it asks no server about anyone's games.

MAME rates its games itself, so the built-in player's own MAME is asked.

Usage: Scripts/compatibility/update.py [--mame <core> --player <OmniEmuPlayer>] [id ...]
"""

import argparse
import html
import json
import re
import subprocess
import sys
import urllib.request
import xml.etree.ElementTree as ElementTree
from pathlib import Path

RESOURCES = Path(__file__).resolve().parents[2] / "Sources/OmniEmu/Resources"
PERFECT, PLAYABLE, FLAWED, MENUS, BROKEN = 5, 4, 3, 2, 1


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(request, timeout=120) as answer:
        return answer.read().decode("utf-8")


def rpcs3():
    levels = {"Playable": PLAYABLE, "Ingame": FLAWED, "Intro": MENUS, "Loadable": BROKEN, "Nothing": BROKEN}
    games = json.loads(fetch("https://rpcs3.net/compatibility?api=v1&export"))["results"]
    for code, game in games.items():
        yield code, "", levels.get(game["status"])


def pcsx2():
    # GameDatabaseSchema::Compatibility: nothing, intro, menu, in game, playable, perfect.
    levels = {1: BROKEN, 2: MENUS, 3: MENUS, 4: FLAWED, 5: PLAYABLE, 6: PERFECT}
    text = fetch("https://raw.githubusercontent.com/PCSX2/pcsx2/master/bin/resources/GameIndex.yaml")
    for entry in re.split(r"^(?=\S)", text, flags=re.M):
        rating = re.search(r"^  compat: (\d)", entry, re.M)
        if not rating:
            continue
        code = entry.split(":", 1)[0].strip('"')
        # The English name of a Japanese game is what its files are called.
        names = [re.search(rf'^  {key}: "(.*?)"', entry, re.M) for key in ("name-en", "name")]
        title = next((name.group(1) for name in names if name), "")
        yield code, title, levels.get(int(rating.group(1)))


def shadps4():
    levels = {
        "status-playable": PLAYABLE, "status-ingame": FLAWED, "status-menus": MENUS,
        "status-boots": BROKEN, "status-nothing": BROKEN,
    }
    games = json.loads(fetch(
        "https://github.com/shadps4-compatibility/shadps4-game-compatibility/releases/latest/download/compatibility_data.json"
    ))
    for code, systems in games.items():
        # How it runs on a Mac tells most.
        for system in ("os-macOS", "os-linux", "os-windows"):
            if level := levels.get(systems.get(system, {}).get("status")):
                yield code, systems[system]["name"], level
                break


def xenia():
    levels = {"Playable": PLAYABLE, "Gameplay": FLAWED, "Loads": MENUS, "Unplayable": BROKEN}
    games = json.loads(fetch(
        "https://raw.githubusercontent.com/xenia-manager/database/main/data/game-compatibility/canary.json"
    ))
    for game in games:
        yield game["id"] or "", game["title"], levels.get(game["state"])


def xemu():
    levels = {"Perfect": PERFECT, "Playable": PLAYABLE, "Starts": FLAWED, "Intro": MENUS, "Broken": BROKEN}
    for game in json.loads(fetch("https://xemu.app/compat.json")):
        code = re.search(r"/titles/([0-9a-fA-F]{8})", game["url"])
        yield code.group(1).upper() if code else "", game["name"], levels.get(game["status"])


def cemu():
    levels = {"Perfect": PERFECT, "Playable": PLAYABLE, "Runs": FLAWED, "Loads": MENUS, "Unplayable": BROKEN}
    row = re.compile(r'<td class="title"><a[^>]*>(.*?)</a></td>.*?<td class="rating"><img[^>]*title="(\w+)"', re.S)
    for title, rating in row.findall(fetch("https://compat.cemu.info/")):
        yield "", html.unescape(title), levels.get(rating)


def mame(core, player):
    asked = subprocess.Popen([player, "--core", core, "--ask", "machines"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    for _, machine in ElementTree.iterparse(asked.stdout):
        if machine.tag != "machine":
            continue
        driver = machine.find("driver")
        if driver is not None and machine.get("isbios") != "yes" and machine.get("isdevice") != "yes":
            if driver.get("emulation") == "preliminary":
                level = BROKEN
            else:
                level = {"good": PERFECT, "imperfect": PLAYABLE, "preliminary": FLAWED}[driver.get("status")]
            yield machine.get("name"), "", level
        machine.clear()
    if asked.wait() != 0:
        sys.exit("MAME did not list its machines")


def write(identifier, games):
    lines = sorted({
        f"{code}\t{re.sub(r'\s+', ' ', title).strip()}\t{level}\n" for code, title, level in games if level
    })
    # A page that changed shape must not empty a table.
    if len(lines) < 500:
        sys.exit(f"{identifier}: only {len(lines)} games, so its table stays as it is")
    (RESOURCES / f"compatibility-{identifier}.tsv").write_text("".join(lines), encoding="utf-8")
    print(f"{identifier}: {len(lines)} games")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mame", help="mame_libretro.dylib of the built-in player")
    parser.add_argument("--player", help="the OmniEmuPlayer program inside OmniEmu.app")
    parser.add_argument("ids", nargs="*", help="only these tables")
    arguments = parser.parse_args()
    sources = {"cemu": cemu, "pcsx2": pcsx2, "rpcs3": rpcs3, "shadps4": shadps4, "xemu": xemu, "xenia": xenia}
    if arguments.mame and arguments.player:
        sources["mame"] = lambda: mame(arguments.mame, arguments.player)
    for identifier in arguments.ids or sources:
        if identifier not in sources:
            sys.exit(f"{identifier}: unknown, or MAME without --mame and --player")
        write(identifier, sources[identifier]())


if __name__ == "__main__":
    main()
