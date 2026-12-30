# SPDX-FileCopyrightText: Copyright 2026 OmniEmu
# SPDX-License-Identifier: MPL-2.0
"""Makes a Wii U program (RPX) out of one PowerPC object.

Usage: make_rpx.py <object> <program>

Stands in for the Wii U's own linker. An RPX keeps the object's relocations for
the console to apply, so what is left is to give the sections addresses, name
the functions that come from coreinit, and add the two sections every RPX ends
with. What the object does not define is looked for in coreinit.
"""

import struct
import sys
import zlib
from dataclasses import astuple, dataclass
from pathlib import Path

SHT_SYMTAB, SHT_RELA, SHT_NOBITS = 2, 4, 8
SHT_RPL_IMPORTS, SHT_RPL_CRCS, SHT_RPL_FILEINFO = 0x80000002, 0x80000003, 0x80000004
SHF_WRITE, SHF_ALLOC, SHF_EXECUTE = 1, 2, 4
TEXT, DATA, LOADER = 0x02000000, 0x10000000, 0xC0000000
LIBRARY = b"coreinit"


@dataclass
class Section:
    name: int
    type: int
    flags: int
    address: int
    offset: int
    size: int
    link: int
    info: int
    align: int
    entry_size: int
    content: bytearray

    def header(self):
        return struct.pack(">10I", *astuple(self)[:10])


def read_sections(data):
    table, = struct.unpack_from(">I", data, 0x20)
    count, names = struct.unpack_from(">HH", data, 0x30)
    sections = []
    for i in range(count):
        fields = struct.unpack_from(">10I", data, table + i * 40)
        _, kind, _, _, offset, size, *_ = fields
        content = b"" if kind == SHT_NOBITS else data[offset:offset + size]
        sections.append(Section(*fields, bytearray(content)))
    return sections, names


def place(sections):
    """Gives each loaded section its address; returns the end of code and data."""
    ends = {TEXT: TEXT, DATA: DATA}
    for section in sections:
        if not section.flags & SHF_ALLOC or not section.size:
            continue
        region = TEXT if section.flags & SHF_EXECUTE else DATA
        if region == DATA:
            section.flags |= SHF_WRITE  # the console knows no other kind of data
        align = max(section.align, 4)
        section.address = (ends[region] + align - 1) // align * align
        ends[region] = section.address + section.size
    return ends[TEXT] - TEXT, ends[DATA] - DATA


def add_imports(sections):
    """Turns undefined symbols into imports, and moves the others with their sections."""
    index = len(sections)
    table = next(section for section in sections if section.type == SHT_SYMTAB)
    names = sections[table.link].content
    count = 0
    entry = None
    for at in range(16, len(table.content), 16):
        name, value, size, info, other, home = struct.unpack_from(">IIIBBH", table.content, at)
        if home == 0:
            count += 1
            home, value = index, LOADER + 8 * count
        elif home < index:
            value += sections[home].address
            if names[name:].startswith(b"_start\0"):
                entry = value
        struct.pack_into(">IIIBBH", table.content, at, name, value, size, info, other, home)
    # A count and a checksum, then the library's name, and 8 bytes a symbol.
    content = struct.pack(">II", count, 0) + LIBRARY + b"\0"
    content = bytearray(content.ljust(8 + max(count * 8, 24), b"\0"))
    sections.append(Section(0, SHT_RPL_IMPORTS, SHF_ALLOC | SHF_EXECUTE, LOADER, 0, len(content), 0, 0,
                            4, 0, content))
    if entry is None:
        raise SystemExit("no _start")
    return entry, len(content)


def move_relocations(sections):
    for section in sections:
        if section.type != SHT_RELA:
            continue
        base = sections[section.info].address
        for at in range(0, len(section.content), 12):
            offset, = struct.unpack_from(">I", section.content, at)
            struct.pack_into(">I", section.content, at, base + offset)


def file_info(text_size, data_size, loader_size):
    fields = [0] * 24
    fields[0] = 0xCAFE0402
    fields[1], fields[2] = text_size, 32
    fields[3], fields[4] = data_size, 4096
    fields[5], fields[6] = loader_size, 4
    fields[9] = fields[10] = 0x8000  # no small data
    fields[13] = 2  # a program, not a library
    return bytearray(struct.pack(">24I", *fields))


def rpx(data):
    sections, names = read_sections(data)
    text_size, data_size = place(sections)
    entry, loader_size = add_imports(sections)
    move_relocations(sections)
    info = file_info(text_size, data_size, loader_size)
    sums = [zlib.crc32(bytes(section.content)) for section in sections] + [0, zlib.crc32(bytes(info))]
    for kind, content in ((SHT_RPL_CRCS, bytearray(struct.pack(f">{len(sums)}I", *sums))),
                          (SHT_RPL_FILEINFO, info)):
        sections.append(Section(0, kind, 0, 0, 0, len(content), 0, 0, 4, 0, content))

    start = 64 + 40 * len(sections)
    body = bytearray()
    for section in sections:
        body += bytes(-len(body) % 32)
        section.offset = start + len(body) if section.content else 0
        body += section.content
    header = b"\x7fELF" + bytes([1, 2, 1, 0xCA, 0xFE]) + bytes(7) + struct.pack(
        ">HHIIIIIHHHHHH", 0xFE01, 20, 1, entry, 0, 64, 0, 52, 0, 0, 40, len(sections), names)
    return header.ljust(64, b"\0") + b"".join(section.header() for section in sections) + bytes(body)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    Path(sys.argv[2]).write_bytes(rpx(Path(sys.argv[1]).read_bytes()))
