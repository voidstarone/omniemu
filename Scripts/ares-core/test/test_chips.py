#!/usr/bin/env python3
# SPDX-FileCopyrightText: Copyright 2026 Tom Lee
# SPDX-License-Identifier: GPL-3.0-only
"""Compares the chips the core stands in for with the chips' own programs.

    test_chips.py <player> <core> <folder with dsp1.rom and the others>
"""
import random
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from chip_rom import CHIPS, IDLE, MARK, READ, WAIT, WRITE, make

PLAYER, CORE, PROGRAMS = sys.argv[1:4]


def words(random_, count, limit=0x7FFF):
    return [random_.randint(-limit, limit) & 0xFFFF for _ in range(count)]


class ChipTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def answers(self, name, steps, with_program):
        chip = CHIPS[name]
        system = self.folder / ("with" if with_program else "without")
        system.mkdir(exist_ok=True)
        if with_program:
            (system / f"{chip.name.lower()}.rom").write_bytes(Path(PROGRAMS, f"{chip.name.lower()}.rom").read_bytes())
        rom, state = self.folder / "game.sfc", self.folder / "state"
        rom.write_bytes(make(chip, steps))
        result = subprocess.run([PLAYER, CORE, system, rom, "run=240", "state", f"keep={state}"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        data = state.read_bytes()
        place = data.find(MARK)
        self.assertGreaterEqual(place, 0, "the game did not start")
        count = sum(step[0] == READ for step in steps)
        return data[place + len(MARK):place + len(MARK) + count]

    def compare(self, name, steps, sizes, labels, tolerance=0):
        """`sizes` are the answers' lengths in bytes, for `labels`."""
        real, ours = (self.answers(name, steps, with_program) for with_program in (True, False))
        self.assertGreater(len(set(real)), min(len(real) // 2, 8), "the chip said nothing")
        place, wrong = 0, []
        for size, label in zip(sizes, labels):
            a, b = (data[place:place + size] for data in (real, ours))
            place += size
            def number(data, i): return int.from_bytes(data[i:i + 2], "little", signed=True)
            if label != "start" and any(abs(number(a, i) - number(b, i)) > tolerance for i in range(0, size, 2)):
                wrong.append(f"{label}: {a.hex(' ', 2)}, not {b.hex(' ', 2)}")
        self.assertEqual(wrong, [], f"{len(wrong)} of {len(sizes)}")

    def test_dsp1(self):
        # Command, words in, words out; the ranges are those that make sense.
        commands = ((0x00, 2, 1), (0x20, 2, 1), (0x10, 2, 2), (0x04, 2, 2), (0x08, 3, 2), (0x18, 4, 1), (0x28, 3, 1),
                    (0x0C, 3, 2), (0x1C, 6, 3), (0x01, 4, 0), (0x0D, 3, 3), (0x03, 3, 3), (0x0B, 3, 1), (0x14, 6, 3))
        for name in ("dsp1", "dsp1b"):
            with self.subTest(name):
                chip, chance = CHIPS[name], random.Random(1)
                steps, sizes, labels = [], [], []

                def send(value):
                    steps.extend([(WAIT, chip.status), (WRITE, chip.data, value & 0xFF)])

                for _ in range(9):
                    for command, takes, gives in commands:
                        values = words(chance, takes, 0x3FFF)
                        send(command)
                        for value in values:
                            send(value)
                            steps.append((WRITE, chip.data, value >> 8))
                        steps += [(WAIT, chip.status)] + [(READ, chip.data), (READ, chip.data)] * gives
                        if gives:
                            sizes.append(gives * 2)
                            labels.append(f"{command:02x} {' '.join(f'{v:04x}' for v in values)}")
                self.compare(name, steps, sizes, labels)

    def test_dsp1_projection(self):
        chip, chance = CHIPS["dsp1b"], random.Random(2)
        steps, sizes, labels = [], [], []

        def command(number, values, gives):
            steps.extend([(WAIT, chip.status), (WRITE, chip.data, number)])
            for value in values:
                steps.extend([(WAIT, chip.status), (WRITE, chip.data, value & 0xFF), (WRITE, chip.data, value >> 8 & 0xFF)])
            steps.extend([(WAIT, chip.status)] + [(READ, chip.data), (READ, chip.data)] * gives)
            sizes.append(gives * 2)
            labels.append(f"{number:02x} {values}")

        for _ in range(12):
            # A camera as a racing game has it, and points before it.
            command(0x02, [chance.randint(0, 4095), chance.randint(0, 4095), chance.randint(0, 200),
                           chance.randint(200, 400), 256, chance.randint(-0x8000, 0x7FFF), 0x3000], 4)
            for _ in range(3):
                command(0x06, [chance.randint(0, 4095), chance.randint(0, 4095), chance.randint(0, 100)], 3)
                command(0x0E, [chance.randint(-128, 127), chance.randint(0, 111)], 2)
        self.compare("dsp1b", steps, sizes, labels)

    def test_dsp2(self):
        chip, chance = CHIPS["dsp2"], random.Random(3)
        steps, sizes, labels = [], [], []

        def command(number, values, gives):
            for value in (number, *values):
                steps.extend([(WAIT, chip.status), (WRITE, chip.data, value)])
            steps.extend([step for _ in range(gives) for step in ((WAIT, chip.status), (READ, chip.data))])
            sizes.append(gives)
            labels.append(f"{number:02x} {bytes(values).hex()}")

        def data(count): return [chance.randint(0, 255) for _ in range(count)]

        for _ in range(4):
            command(0x01, data(32), 32)          # tiles
            command(0x03, [chance.randint(0, 15)], 0)
            command(0x05, [8] + data(16), 8)     # one picture over another
            command(0x06, [8] + data(8), 8)      # mirrored
            command(0x09, data(4), 4)            # a product
            command(0x0D, [16, 8] + data(8), 4)  # smaller or larger
        self.compare("dsp2", steps, sizes, labels)

    def test_dsp4(self):
        # A product, a part of the road, and four numbers in one. The rest
        # only makes sense for a race.
        # What the first and last value of 0A do is not known; it is little.
        for command, takes, gives, tolerance in ((0x00, 2, 2, 0), (0x0A, 3, 4, 6), (0x11, 4, 1, 0)):
            with self.subTest(f"{command:02x}"):
                chip, chance = CHIPS["dsp4"], random.Random(4)
                steps, sizes, labels = [], [], []
                for _ in range(40):
                    values = words(chance, takes)
                    if command == 0x0A:
                        values[0], values[2] = values[0] & 0xFF, values[2] & 0xFF
                    for value in (command, *values):
                        for byte in (value & 0xFF, value >> 8):
                            steps.extend([(WAIT, chip.status), (WRITE, chip.data, byte)])
                    steps.extend([step for _ in range(gives * 2) for step in ((WAIT, chip.status), (READ, chip.data))])
                    sizes.append(gives * 2)
                    labels.append(f"{command:02x} {values}")
                self.compare("dsp4", steps, sizes, labels, tolerance)

    def test_st010(self):
        chip, chance = CHIPS["st010"], random.Random(5)
        base = chip.data
        # The chip starts when its answer is read, with the command that
        # happens to be in its memory.
        steps, sizes, labels = [(READ, 0x600000), (READ, 0x600000), (IDLE, 60000)], [2], ["start"]
        for _ in range(12):
            for command, takes, places in (
                (0x01, 4, (0x10, 0x12)), (0x06, 4, (0x10, 0x12, 0x14, 0x16)), (0x08, 6, (0x10, 0x12, 0x14, 0x16)),
            ):
                values = words(chance, takes // 2, 0x3FFF)
                for i, value in enumerate(values):
                    steps += [(WRITE, base + i * 2, value & 0xFF), (WRITE, base + i * 2 + 1, value >> 8)]
                steps += [(WRITE, base + 0x20, command), (WRITE, base + 0x21, 0x80), (WAIT, base + 0x21, True)]
                for place in places:
                    steps += [(READ, base + place), (READ, base + place + 1)]
                sizes.append(len(places) * 2)
                labels.append(f"{command:02x} {values}")
        self.compare("st010", steps, sizes, labels)

    def test_st010_drivers(self):
        chip, chance = CHIPS["st010"], random.Random(7)
        base = chip.data

        def run(name, command, memory, places, tolerance=0):
            """`memory` and `places` are words by their address."""
            steps = [(READ, 0x600000), (READ, 0x600000), (IDLE, 60000)]
            for place, value in memory.items():
                steps += [(WRITE, base + place, value & 0xFF), (WRITE, base + place + 1, value >> 8 & 0xFF)]
            steps += [(WRITE, base + 0x20, command), (WRITE, base + 0x21, 0x80), (WAIT, base + 0x21, True)]
            for place in places:
                steps += [(READ, base + place), (READ, base + place + 1)]
            with self.subTest(name):
                self.compare("st010", steps, [2] + [2] * len(places), ["start"] + [f"{place:03x}" for place in places],
                             tolerance)

        placings = chance.sample(range(1, 0x7FFF), 10)
        run("who is ahead", 0x02, {0x24: 10, **{0x40 + i * 2: value for i, value in enumerate(placings)},
                                   **{0x80 + i * 2: i for i in range(10)}},
            [*range(0x40, 0x54, 2), *range(0x80, 0x94, 2)])
        run("two products", 0x03, {0: 0x1234, 2: 0x2345, 4: 0x3456}, [0x10, 0x12, 0x14, 0x16])
        for x, y in ((300, 400), (1234, 5678), (17, 9000)):
            # The chip only guesses it; ours is right.
            run(f"length of {x} {y}", 0x04, {0: x, 2: y}, [0x10], tolerance=round(0.05 * (x * x + y * y) ** 0.5))
        for angle in (0x0000, 0x1700, 0x9C00):
            run(f"ground from {angle:04x}", 0x07, {0: angle},
                [first + i * 2 for first in (0xF0, 0x250, 0x3B0, 0x510) for i in range(0, 176, 5)])
        for number in range(8):
            run(f"driver {number}", 0x05, {
                0xC0: chance.randint(100, 4000), 0xC2: chance.randint(100, 4000),
                0xC4: 0, 0xC6: chance.randint(100, 4000), 0xC8: 0, 0xCA: chance.randint(100, 4000),
                0xCC: chance.randint(0, 0xFFFF), 0xD4: 0x300, 0xD6: 0x10, 0xD8: 0x800,
                0xDA: 0, 0xDC: 0, 0xDE: chance.randint(100, 4000), 0xE0: chance.randint(100, 4000),
            }, [0xC0, 0xC2, 0xC4, 0xC6, 0xC8, 0xCA, 0xCC, 0xD4, 0xDC])

    def test_cx4(self):
        chance = random.Random(6)
        steps, sizes, labels = [], [], []
        registers, busy = 0x007F80, 0x007F5E
        # The chip's program is in the cartridge, so only its memory, which
        # both have, can be tried without a game.
        for _ in range(24):
            place, value = chance.randint(0, 0xBFF), chance.randint(0, 255)
            steps += [(WRITE, 0x006000 + place, value), (READ, 0x006000 + place), (READ, 0x006000 + place)]
            sizes.append(2)
            labels.append(f"memory {place:03x}")
        for register in range(0, 0x30):
            value = chance.randint(0, 255)
            steps += [(WRITE, registers + register, value), (READ, registers + register), (READ, busy)]
            sizes.append(2)
            labels.append(f"register {register:02x}")
        self.compare("cx4", steps, sizes, labels)


if __name__ == "__main__":
    unittest.main(argv=sys.argv[:1] + sys.argv[4:])
