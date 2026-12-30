# The Super Nintendo, Mega Drive and Mega CD core

[ares](https://github.com/ares-emulator/ares) emulates these consoles well, and
its licence, unlike that of Snes9x and Genesis Plus GX, lets a program that is
sold use it. There is no libretro core of it that has the guns, so this is one.

- `ares.patch` has the changes to ares, for the commit named in `build.sh`, and
  `ares/` the files added to it: the Menacer, the Justifiers and the Team Player
  for the Mega Drive, and discs that are read while they play instead of being
  held in memory.
- `core/` is the libretro core: games, pictures, sound, pads and guns.
- `chips/` and `bsnes.patch` stand in for the chips in some Super Nintendo
  cartridges; see below.
- `build.sh <work folder>` fetches and builds everything and leaves
  `ares_libretro.dylib`, with its folder `ares_libretro_libs`, in
  `<work folder>/out`. It needs Xcode, CMake and Ninja, about 300 MB, and
  `JOBS=4` for fewer jobs than 8. The core is for Apple silicon, macOS 13.4 on.

## Playing

Games are `.sfc`, `.smc`, `.md`, `.gen` and `.smd` files; discs are `.cue`,
`.chd` and `.iso`. The only option is `ares_region`: `auto`, `NTSC-U`, `NTSC-J`
or `PAL`.

| Device | Port | What |
| --- | --- | --- |
| `RETRO_DEVICE_JOYPAD` | any | a pad; on the Mega Drive with six buttons if the game knows them |
| `0x101` | 2 (Super Nintendo) | Super Multitap |
| `260` | 2 (Super Nintendo) | Super Scope |
| `516`, `772` on the next | 2 (Super Nintendo) | one or two Justifiers |
| `0x101`, `0x201` | any (Mega Drive) | a pad with three or six buttons |
| `0x601`, `0x701` | any (Mega Drive) | Team Player, for three or six buttons |
| `516` | 2 (Mega Drive) | Menacer |
| `772` | 2 (Mega Drive) | one or two Justifiers |

Ports count players without a gap: whoever follows a multitap comes after its
last pad. Guns report `RETRO_DEVICE_LIGHTGUN`. The Menacer's A, B, C and Start
are the trigger, AUX A, AUX B and Start.

There are no cheats and there is no Mega CD RAM cartridge.

## Files

In the system folder:

| File | What |
| --- | --- |
| `bios_CD_U.bin`, `bios_CD_E.bin`, `bios_CD_J.bin` | the Mega CD's BIOS, for its games only |
| `<chip>.rom` | a chip's own program, such as `st018.rom`; a game that has it at its end needs none |

## The programs of Nintendo and Sega

ares comes with the programs of consoles and cartridge chips. None of them is
built into this core, except the 64 bytes that start the Super Nintendo's sound
chip, without which no emulator of it runs. `check_firmware.py` looks for the
others in the finished core, and `build.sh` fails if it finds one.

Games with a DSP-1, DSP-2, DSP-4, ST010 or Cx4 run all the same, on bsnes' code
that does what the chips did. `bsnes.patch` computes the tables it had copied
from them, and corrects what `test/test_chips.py` found to differ: the DSP-1's
rounding and early distance error, the DSP-2's product and scaling, and the
order of numbers in two of the DSP-4's commands. Games with a DSP-3, ST011 or
ST018 need the user's own file. All three are for one Japanese game each.

## Tests

    c++ -std=c++20 -O2 -ISources/CLibretro Scripts/ares-core/test/player.cpp -o player
    Scripts/ares-core/test/test_core.py player ares_libretro.dylib
    Scripts/ares-core/test/test_chips.py player ares_libretro.dylib <folder with the chips' programs>

They play cartridges they make themselves. `test_core.py` tries the Mega Drive's
guns and Team Player. `test_chips.py` compares each chip with its own program,
as ares runs it; of the Cx4 it only tries the memory, and of the DSP-4 not the
road, as those need their games.

## Licence

What is written here is GPL-3.0-only, as are `chips/` together with bsnes, which
is GPL-3.0-or-later. ares is ISC. So the whole core is GPL-3.0-only, and whoever
gets it must be able to get this source too. `ares_libretro_libs/licenses` has
the texts of all that is in it.
