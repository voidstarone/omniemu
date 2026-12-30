#!/usr/bin/env python3
# SPDX-FileCopyrightText: Copyright 2026 Tom Lee
# SPDX-License-Identifier: GPL-3.0-only
"""Tries what is in the core's controller ports with test games made here.

    test_core.py <player> <core>
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from chip_rom import IDLE, MARK, NO_CHIP, READ, WRITE, make

HERE = Path(__file__).parent
PLAYER, CORE = sys.argv[1:3]
TRIGGER, B, C, START, OFFSCREEN, RELOAD = 1 << 2, 1 << 3, 1 << 4, 1 << 6, 1 << 15, 1 << 16
MENACER, JUSTIFIERS, THREE, SIX, TEAM, TEAM_SIX = 516, 772, 0x101, 0x201, 0x601, 0x701


class PortTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def hear(self, game, device, *commands, flags=(), port=1):
        """What the game heard, after half a second."""
        rom, saves = self.folder / "game.md", self.folder / "saves"
        subprocess.run([sys.executable, HERE / "controller_rom.py", game, rom, *flags], check=True)
        result = subprocess.run(
            [PLAYER, CORE, self.folder, rom, f"device={port},{device}", *commands, "run=30", f"memory={saves}"],
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        data = saves.read_bytes()
        # The game writes every other byte; the core keeps only those.
        return data[1::2] if data[0::2].count(data[0]) == len(data) // 2 and data[0] in (0, 0xFF) else data

    def gun(self, x, y, buttons=0, port=1):
        return f"gun={port},{x},{y},{buttons:x}"

    def test_games_tell_controllers_apart(self):
        numbers = {MENACER: 0, JUSTIFIERS: 1, THREE: 0xD, SIX: 0xD, TEAM: 7, TEAM_SIX: 7}
        for device, number in numbers.items():
            self.assertEqual(self.hear("menacer", device)[0], number, device)

    def test_menacer_buttons(self):
        for buttons, heard in ((0, 0), (B, 1), (TRIGGER, 2), (C, 4), (START, 8), (RELOAD, 2)):
            self.assertEqual(self.hear("menacer", MENACER, self.gun(.5, .5, buttons))[1], heard, buttons)

    def test_menacer_sees_the_beam(self):
        # Column, row, and the lines and steps from Eke-Eke's notes.
        for x, y, line, step in ((0, 0, 0, 0x52), (.5, .5, 112, 0x9A), (.25, .75, 168, 0x76), (.75, .25, 56, 0xEB)):
            heard = self.hear("menacer", MENACER, self.gun(x, y), flags=["latch"])
            self.assertAlmostEqual(heard[2], line, delta=1)
            self.assertAlmostEqual(heard[3], step, delta=1)
            self.assertGreater(heard[4], 20)

    def test_menacer_without_latch_answers_later(self):
        heard = self.hear("menacer", MENACER, self.gun(0, .5))
        self.assertEqual((heard[2], heard[3]), (104, 0x84))

    def test_no_light_beside_the_screen(self):
        for buttons in (OFFSCREEN, RELOAD | TRIGGER):
            heard = self.hear("menacer", MENACER, self.gun(.5, .5, buttons), flags=["latch"])
            self.assertIn(heard[4], (0, 0xFF), buttons)

    def test_justifiers(self):
        for flags, left, right in ((["h32"], 0x00, 0x7F), (["h32", "latch"], 0x18, 0xEC)):
            heard = self.hear("justifier", JUSTIFIERS, self.gun(0, .25, TRIGGER), self.gun(1, .75, START, port=2),
                              flags=flags)
            self.assertEqual(heard[1:3], bytes([0b10, 0b01]))
            self.assertEqual(heard[3:7], bytes([56, left, 167, right]))
            self.assertGreater(heard[7], 20)

    def test_justifier_alone(self):
        heard = self.hear("justifier", JUSTIFIERS, self.gun(.5, .5), self.gun(.5, .5, OFFSCREEN, port=2), flags=["h32"])
        self.assertEqual(heard[3:5], bytes([112, 0x40]))
        self.assertAlmostEqual(heard[7], 14, delta=3)

    def test_team_player(self):
        # Up, B and Start on the first; A, C and X, Mode on the third.
        pads = [f"pad=1,{1 << 4 | 1 << 0 | 1 << 3:x}", f"pad=3,{1 << 1 | 1 << 8 | 1 << 10 | 1 << 2:x}"]
        heard = self.hear("teamplayer", TEAM, *pads)
        self.assertEqual(heard[1:17].hex(), "030f0000" "00000000" "0e06" "0f0f" "0f09" "0f0f")
        heard = self.hear("teamplayer", TEAM_SIX, *pads)
        self.assertEqual(heard[1:21].hex(), "030f0000" "01010101" "0e060f" "0f0f0f" "0f0903" "0f0f0f")

    def test_team_player_in_the_first_port_moves_the_second(self):
        heard = self.hear("menacer", MENACER, "device=0,1537", self.gun(.5, .5, TRIGGER, port=4))
        self.assertEqual(heard[1], 2)


class SuperNintendoPortTests(unittest.TestCase):
    MULTITAP, SCOPE, JUSTIFIERS_ = 0x101, 260, 516
    PORT_2, PINS = 0x4017, 0x4201

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def hear(self, steps, *commands):
        rom, state = self.folder / "game.sfc", self.folder / "state"
        rom.write_bytes(make(NO_CHIP, steps))
        result = subprocess.run([PLAYER, CORE, self.folder, rom, *commands, "run=60", "state", f"keep={state}"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        data = state.read_bytes()
        place = data.index(MARK) + len(MARK)
        return data[place:place + sum(step[0] == READ for step in steps)]

    LATCH = [(WRITE, 0x4016, 1), (WRITE, 0x4016, 0)]
    # Half a second, so that everybody has pressed.
    START = [(IDLE, 60000)]

    @staticmethod
    def number(heard, line=0):
        return "".join(str(byte >> line & 1) for byte in heard)

    def test_multitap(self):
        steps = [*self.START, (WRITE, self.PINS, 0xFF), *self.LATCH, *[(READ, self.PORT_2)] * 16,
                 (WRITE, self.PINS, 0x7F), *[(READ, self.PORT_2)] * 16]
        # One button each: B, Y, Select and Start.
        heard = self.hear(steps, f"device=1,{self.MULTITAP}", *[f"pad={port},{1 << port - 1:x}" for port in range(1, 5)])
        names = [self.number(heard[start:start + 16], line) for start in (0, 16) for line in (0, 1)]
        self.assertEqual(names, ["1" + "0" * 15, "01" + "0" * 14, "001" + "0" * 13, "0001" + "0" * 12])

    @staticmethod
    def light():
        """Asks for the column and row the gun saw."""
        return [(READ, 0x213F), (IDLE, 20000), (READ, 0x213F),
                (READ, 0x213C), (READ, 0x213C), (READ, 0x213D), (READ, 0x213D)]

    def saw(self, heard):
        self.assertTrue(heard[1] & 0x40, "no light")
        return heard[2] | (heard[3] & 1) << 8, heard[4] | (heard[5] & 1) << 8

    def test_super_scope(self):
        fire, cursor, turbo, pause = 1 << 2, 1 << 3, 1 << 4, 1 << 6
        steps = [*self.START, (WRITE, self.PINS, 0xFF), *self.LATCH, *[(READ, self.PORT_2)] * 16, *self.light()]
        for button, heard_at in ((fire, 0), (cursor, 1), (turbo, 2), (pause, 3)):
            heard = self.hear(steps, f"device=1,{self.SCOPE}", f"gun=1,.5,.5,{button:x}")
            bits = self.number(heard[:16])
            self.assertEqual(bits[8:], "11111111", "not a Super Scope")
            # Pause is only heard at first.
            if button != pause:
                self.assertEqual(bits[:4].index("1"), heard_at, bits)
            column, row = self.saw(heard[16:])
            self.assertAlmostEqual(row, 112, delta=3)
            self.assertAlmostEqual(column, 128 + 24, delta=30)

    def test_justifiers(self):
        steps = [*self.START, (WRITE, self.PINS, 0xFF)]
        for _ in range(2):  # each time the other gun
            steps += [*self.LATCH, *[(READ, self.PORT_2)] * 32, *self.light()]
        heard = self.hear(steps, f"device=1,{self.JUSTIFIERS_}", "device=2,772", "gun=1,.25,.25,4", "gun=2,.75,.75,40")
        seen = {}
        for start in (0, 38):
            bits = self.number(heard[start:start + 32])
            self.assertEqual(bits[:28], "000000000000" "1110" "01010101" "1001", "trigger on one, start on two")
            seen[bits[28]] = self.saw(heard[start + 32:start + 38])
        self.assertEqual(set(seen), {"0", "1"})
        rows = sorted(row for _, row in seen.values())
        self.assertAlmostEqual(rows[0], 56, delta=3)
        self.assertAlmostEqual(rows[1], 168, delta=3)
        columns = sorted(column for column, _ in seen.values())
        self.assertAlmostEqual(columns[1] - columns[0], 128, delta=4)


if __name__ == "__main__":
    unittest.main(argv=sys.argv[:1])
