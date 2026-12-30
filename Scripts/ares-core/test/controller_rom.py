#!/usr/bin/env python3
# SPDX-FileCopyrightText: Copyright 2026 Tom Lee
# SPDX-License-Identifier: GPL-3.0-only
"""Makes a Mega Drive game that tries what is in the second controller port.

    controller_rom.py menacer|justifier|teamplayer <rom> [latch] [h32]

It talks to the port the way games do, and keeps what it hears in its save
memory, in the odd bytes:

    all         0 the device's number from Sega's own test
    menacer     1 buttons   2, 3 V and H counter   4 frames with light
    justifier   1, 2 buttons of each gun   3 to 6 V and H of each   7 light
    teamplayer  1 to 24 the nibbles it sends
"""
import struct
import sys

DATA, CTRL, VDP, HV = 0xA10005, 0xA1000B, 0xC00004, 0xC00008
SAVES = 0x200001
RAM = 0xFF0000


class Code:
    """Just the 68000 instructions this takes."""

    def __init__(self, start):
        self.start, self.words, self.labels, self.fixes = start, [], {}, []

    def emit(self, *words):
        self.words += [word & 0xFFFF for word in words]

    def here(self):
        return self.start + len(self.words) * 2

    def label(self, name):
        self.labels[name] = self.here()

    @staticmethod
    def long(value):
        return (value >> 16) & 0xFFFF, value & 0xFFFF

    def branch(self, op, name):
        self.fixes.append((len(self.words) + 1, name))
        self.emit(op, 0)

    def finish(self):
        for place, name in self.fixes:
            self.words[place] = (self.labels[name] - (self.start + place * 2)) & 0xFFFF
        return struct.pack(f">{len(self.words)}H", *self.words)

    # d0 to d7 are data registers, addresses are absolute
    def put(self, value, address): self.emit(0x13FC, value, *self.long(address))          # move.b #v,a
    def put_word(self, value, address): self.emit(0x33FC, value, *self.long(address))     # move.w #v,a
    def load(self, address, d): self.emit(0x1039 | d << 9, *self.long(address))           # move.b a,d
    def load_word(self, address, d): self.emit(0x3039 | d << 9, *self.long(address))      # move.w a,d
    def store(self, d, address): self.emit(0x13C0 | d, *self.long(address))               # move.b d,a
    def store_word(self, d, address): self.emit(0x33C0 | d, *self.long(address))          # move.w d,a
    def copy(self, source, target): self.emit(0x13F9, *self.long(source), *self.long(target))
    def add_one(self, address): self.emit(0x5239, *self.long(address))                    # addq.b #1,a
    def set(self, value, d): self.emit(0x7000 | d << 9 | value & 0xFF)                    # moveq
    def keep(self, bits, d): self.emit(0x0200 | d, bits)                                  # andi.b
    def mix(self, source, d): self.emit(0x8000 | d << 9 | source)                         # or.b
    def shift_right(self, count, d): self.emit(0xE008 | (count & 7) << 9 | d)             # lsr.b
    def shift_left(self, count, d): self.emit(0xE108 | (count & 7) << 9 | d)              # lsl.b
    def wait(self, count=8): self.emit(*[0x4E71] * count)                                 # nop
    def jump(self, name): self.branch(0x6000, name)
    def if_equal(self, name): self.branch(0x6700, name)
    def if_not_equal(self, name): self.branch(0x6600, name)
    def call(self, name): self.branch(0x6100, name)
    def back(self): self.emit(0x4E75)


def save(number):
    return SAVES + number * 2


def device_number(c):
    """The four bits games tell controllers by."""
    c.put(0x40, CTRL)
    c.set(0, 7)
    for th in (0x40, 0x00):
        c.put(th, DATA)
        c.wait()
        c.load(DATA, 0)
        for bits in (0x0C, 0x03):
            c.emit(0x1200)  # move.b d0,d1
            c.keep(bits, 1)
            c.emit(0x56C1)  # sne d1
            c.keep(1, 1)
            c.emit(0xDE07)  # add.b d7,d7
            c.mix(1, 7)
    c.store(7, save(0))


def menacer(c):
    c.label("frame")
    c.put(0xB0, CTRL)
    for value in (0xFF, 0xDF, 0xFF, 0xDF):
        c.put(value, DATA)
    c.wait(4)
    c.load(DATA, 0)
    c.keep(0x0F, 0)
    c.store(0, save(1))
    c.put(0xFF, DATA)
    c.put(0xCF, DATA)
    c.back()
    c.label("light")
    c.load_word(HV, 0)
    c.store(0, save(3))
    c.emit(0xE048)  # lsr.w #8,d0
    c.store(0, save(2))
    c.add_one(save(4))
    c.emit(0x4E73)


def justifier(c):
    c.label("frame")
    c.put(0xB0, CTRL)
    for gun, select in enumerate((0x00, 0x20)):
        c.put(select, DATA)
        c.load(DATA, 0)
        c.load(DATA, 0)
        c.keep(0x03, 0)
        c.store(0, save(1 + gun))
        c.put(select | 0x10, DATA)
    # The guns take turns.
    c.emit(0x0A39, 0x20, *c.long(RAM))  # eori.b #$20,ram
    c.load(RAM, 0)
    c.keep(0x20, 0)
    c.emit(0x0000, 0x10)  # ori.b #$10,d0
    c.store(0, DATA)
    c.keep(0x20, 0)
    c.store(0, DATA)
    c.back()
    c.label("light")
    c.load_word(HV, 0)
    c.load(RAM, 1)
    c.keep(0x20, 1)
    c.if_equal("first")
    c.store(0, save(6))
    c.emit(0xE048)
    c.store(0, save(5))
    c.jump("seen")
    c.label("first")
    c.store(0, save(4))
    c.emit(0xE048)
    c.store(0, save(3))
    c.label("seen")
    c.add_one(save(7))
    c.emit(0x4E73)


def team_player(c):
    c.label("frame")
    c.put(0x60, CTRL)
    c.put(0x60, DATA)
    c.wait()
    c.load(DATA, 0)
    c.keep(0x0F, 0)
    c.store(0, save(1))
    c.put(0x20, DATA)
    c.wait()
    c.load(DATA, 0)
    c.keep(0x0F, 0)
    c.store(0, save(2))
    # TR goes to and fro, and TL has to follow before the bits count.
    for n in range(22):
        level = 0x00 if n % 2 == 0 else 0x20
        c.put(level, DATA)
        c.set(100, 2)
        c.label(f"wait{n}")
        c.load(DATA, 0)
        c.emit(0x5302)  # subq.b #1,d2
        c.if_equal(f"late{n}")
        c.emit(0x0800, 4)  # btst #4,d0
        (c.if_not_equal if n % 2 == 0 else c.if_equal)(f"wait{n}")
        c.keep(0x0F, 0)
        c.jump(f"keep{n}")
        c.label(f"late{n}")
        c.set(0xEE - 0x100, 0)
        c.label(f"keep{n}")
        c.store(0, save(3 + n))
    c.put(0x60, DATA)
    c.back()
    c.label("light")
    c.emit(0x4E73)


def main():
    device, path, *flags = sys.argv[1:]
    c = Code(0x200)
    c.emit(0x46FC, 0x2700)  # move #$2700,sr
    # Registers as games have them: mode 5, 224 lines, no interrupts of its own.
    # In register 11, bit 3 lets the port interrupt.
    for register, value in (
        (0, 0x06 if "latch" in flags else 0x04), (1, 0x44), (2, 0x30), (3, 0), (4, 7), (5, 0x78), (7, 0),
        (10, 0xFF), (11, 0x08), (12, 0x00 if "h32" in flags else 0x81), (13, 0x3C), (15, 2), (16, 1), (17, 0), (18, 0),
    ):
        c.put_word(0x8000 | register << 8 | value, VDP)
    c.put(1, 0xA130F1)  # the save memory
    c.put(0, RAM)
    device_number(c)
    c.emit(0x46FC, 0x2000)
    c.label("loop")
    for name, wanted in (("inside", False), ("outside", True)):  # of the picture
        c.label(name)
        c.load_word(VDP, 0)
        c.emit(0x0800, 3)  # btst #3,d0
        (c.if_equal if wanted else c.if_not_equal)(name)
    c.call("frame")
    c.jump("loop")
    {"menacer": menacer, "justifier": justifier, "teamplayer": team_player}[device](c)
    code = c.finish()

    vectors = [0xFFFFFE, 0x200] + [0x200] * 62
    vectors[26] = c.labels["light"]
    rom = bytearray(0x20000)
    rom[:0x100] = struct.pack(">64I", *vectors)
    header = b"SEGA GENESIS    (C)TEST 2026.DEC"
    title = b"OMNIEMU CONTROLLER TEST".ljust(48)
    rom[0x100:0x100 + 32 + 96] = header + title + title
    rom[0x180:0x18E] = b"GM 00000000-00"
    rom[0x190:0x1A0] = b"J".ljust(16)
    rom[0x1A0:0x1B0] = struct.pack(">4I", 0, len(rom) - 1, 0xFF0000, 0xFFFFFF)
    rom[0x1B0:0x1BC] = b"RA\xf8\x20" + struct.pack(">2I", 0x200001, 0x2001FF)
    rom[0x1BC:0x200] = b" " * 0x44
    rom[0x1F0:0x1F3] = b"JUE"
    rom[0x200:0x200 + len(code)] = code
    with open(path, "wb") as file:
        file.write(rom)


if __name__ == "__main__":
    main()
