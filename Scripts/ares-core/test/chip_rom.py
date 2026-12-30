# SPDX-FileCopyrightText: Copyright 2026 Tom Lee
# SPDX-License-Identifier: GPL-3.0-only
"""Makes a Super Nintendo game that talks to the chip in its cartridge, or to
its controllers.

The game goes through a list of steps, and keeps what it reads in the
console's memory behind MARK, where it can be found in a saved state.
"""
import struct

MARK = b"OMNIEMU CHIP TEST"
SCRIPT, RESULTS = 0x9000, 0x2000
WRITE, READ, WAIT, IDLE, END = 1, 2, 3, 4, 0xFF


class Chip:
    """How a cartridge says which chip it has, and where games find it."""

    def __init__(self, name, kind, subtype, title, data, status):
        self.name, self.kind, self.subtype, self.title = name, kind, subtype, title
        self.data, self.status = data, status


NO_CHIP = Chip("", 0x00, 0, "OMNIEMU PORT TEST", None, None)
CHIPS = {
    "dsp1": Chip("DSP1", 0x03, 0, "PILOTWINGS", 0x308000, 0x30C000),
    "dsp1b": Chip("DSP1B", 0x03, 0, "OMNIEMU CHIP TEST", 0x308000, 0x30C000),
    "dsp2": Chip("DSP2", 0x03, 0, "DUNGEON MASTER", 0x308000, 0x30C000),
    "dsp4": Chip("DSP4", 0x03, 0, "TOP GEAR 3000", 0x308000, 0x30C000),
    "st010": Chip("ST010", 0xF3, 0x01, "OMNIEMU CHIP TEST", 0x680000, None),
    "cx4": Chip("Cx4", 0xF3, 0x10, "OMNIEMU CHIP TEST", 0x006000, None),
}


def make(chip, steps):
    """`steps` are (WRITE, address, value), (READ, address), (WAIT, address) for
    bit 7 there, (WAIT, address, True) for it to go, and (IDLE, count)."""
    script = bytearray()
    for kind, *step in steps:
        if kind == WRITE:
            script += bytes([1]) + step[0].to_bytes(3, "little") + bytes([step[1]])
        elif kind == READ:
            script += bytes([2]) + step[0].to_bytes(3, "little")
        elif kind == WAIT:
            script += bytes([4 if len(step) > 1 else 3]) + step[0].to_bytes(3, "little")
        elif kind == IDLE:
            script += bytes([5]) + step[0].to_bytes(3, "little")
    script.append(END)
    assert len(script) < 0x7000 - 0x80

    code, labels, fixes = bytearray(), {}, []

    def emit(*values): code.extend(values)
    def label(name): labels[name] = len(code)
    def branch(op, name): fixes.append((len(code) + 1, name)); emit(op, 0)
    def next_byte(): emit(0xBF, SCRIPT & 0xFF, SCRIPT >> 8, 0x00, 0xE8)  # lda script,x : inx
    def keep(address): emit(0x85, address)                               # sta dp

    emit(0x78, 0x18, 0xFB, 0xC2, 0x10, 0xE2, 0x20)  # sei, native, 16-bit x, 8-bit a
    emit(0xA2, 0xFF, 0x1F, 0x9A)                    # ldx #$1fff : txs
    emit(0xA2, 0, 0)
    label("mark")
    emit(0xBF, 0x00, 0x8F, 0x00, 0x9F, *struct.pack("<H", RESULTS), 0x7E, 0xE8, 0xE0, len(MARK), 0)
    branch(0xD0, "mark")
    emit(0xA2, 0, 0, 0xA0, *struct.pack("<H", len(MARK)))  # x reads the script, y writes
    label("step")
    next_byte()
    emit(0xC9, END)
    branch(0xF0, "end")
    emit(0x48)
    for place in range(3):
        next_byte()
        keep(place)
    emit(0x68)
    for kind, name in ((1, "write"), (2, "read"), (3, "wait"), (4, "wait_low")):
        emit(0xC9, kind)
        branch(0xF0, name)
    label("idle")  # counts the address down
    emit(0xC2, 0x20, 0xC6, 0x00, 0xE2, 0x20)
    branch(0xD0, "idle")
    branch(0x80, "step")
    label("write")
    next_byte()
    emit(0x87, 0x00)
    branch(0x80, "step")
    label("read")
    emit(0xA7, 0x00, 0xDA, 0xBB, 0x9F, *struct.pack("<H", RESULTS), 0x7E, 0xFA, 0xC8)
    branch(0x80, "step")
    label("wait")
    emit(0xA7, 0x00)
    branch(0x10, "wait")
    branch(0x80, "step")
    label("wait_low")
    emit(0xA7, 0x00)
    branch(0x30, "wait_low")
    branch(0x80, "step")
    label("end")
    emit(0x9F & 0)  # brk never runs: the loop below is the end
    code[-1:] = b""
    branch(0x80, "end")
    for place, name in fixes:
        distance = labels[name] - place - 1
        assert -128 <= distance < 128, name
        code[place] = distance & 0xFF

    rom = bytearray(b"\0" * 0x80000)
    rom[:len(code)] = code
    rom[0x0F00:0x0F00 + len(MARK)] = MARK
    start = SCRIPT - 0x8000
    assert start + len(script) < 0x7FB0
    rom[start:start + len(script)] = script
    rom[0x7FBF] = chip.subtype
    rom[0x7FC0:0x7FD5] = chip.title.encode().ljust(21)
    rom[0x7FD5:0x7FDC] = bytes([0x20, chip.kind, 0x09, 0x00, 0x01, 0x33, 0x00])
    rom[0x7FFC:0x7FFE] = struct.pack("<H", 0x8000)
    total = (sum(rom) + 0x1FE) & 0xFFFF
    rom[0x7FDC:0x7FE0] = struct.pack("<2H", total ^ 0xFFFF, total)
    return bytes(rom)
