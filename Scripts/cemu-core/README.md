# The Wii U core

There is no libretro core of [Cemu](https://github.com/cemu-project/Cemu), and
it does not fit in one: it reserves 4 GB for the console's memory, and ends its
own process when a game fails. So `core/cemu_libretro.cpp` is a small core that
runs Cemu as a process of its own. The two share memory, laid out in
`cemu/src/gui/omniemu/link_layout.h`: finished pictures, sound, pads, touch and
rumble.

- `cemu/` holds the files added to Cemu, `omniemu.patch` the changes to its
  own. Both are for the commit named in `build.sh`. They only count when built
  with `ENABLE_OMNIEMU`; other builds of Cemu keep their windows.
- Cemu is then a plain program without windows or a Dock icon. It draws with
  Metal into textures of its own, pauses while the player does, and ends with
  it, even after a crash.
- `build.sh <work folder>` fetches and builds everything and leaves
  `cemu_libretro.dylib`, with its folder `cemu_libretro_libs`, in
  `<work folder>/out`. The two can go anywhere together. It needs Xcode, CMake,
  Ninja and nasm, about 7 GB, and `JOBS=4` for fewer jobs than 8.

It runs from macOS 13.4 on, the oldest that Cemu itself supports. Its libraries
are built for that too, by `triplets/`: vcpkg would take the building Mac's
version, and they could then fail on an older one.

## Playing

Games are `.wua`, `.wud`, `.wux`, `.wuhb` or `.rpx` files, or folders with
`code`, `content` and `meta`. Plain `.elf` homebrew does not start: this Cemu
aborts on it.

| Option | Values | Takes effect |
| --- | --- | --- |
| `cemu_screen` | `tv`, `gamepad`, `both` | at once |
| `cemu_sound` | `tv`, `gamepad`, `both` | at once |
| `cemu_language` | `english`, `japanese`, ... | next start |
| `cemu_async_shaders` | `enabled`, `disabled` | next start |

The TV is 1920x1080 and the GamePad 854x480; `both` puts the GamePad to the
right of the TV, in a picture of 2774x1080. `RETRO_DEVICE_POINTER` on port 0
touches the GamePad's screen where it is shown. While only the TV is shown, the
whole picture stands for it.

Player 1 has the GamePad. Players 2 to 5 get a Pro Controller with the first
button they press. Buttons are where libretro has them, L2 and R2 are ZL and ZR,
Start is + and Select is -. There is no Home button, motion, microphone or
camera, and there are no save states.

## Files

| Where | What |
| --- | --- |
| `<system folder>/cemu/keys.txt` | the user's keys, for encrypted games only: the console's common key, and one per disc for `.wud` and `.wux` |
| `<system folder>/cemu/updates` | updates and add-ons, a folder or `.wua` each |
| `<system folder>/cemu/graphicPacks` | graphic packs |
| `<system folder>/cemu/settings.xml`, `log.txt` | Cemu's settings and log |
| `<save folder>/cemu/mlc01` | the console's storage, with the saves in `usr/save` |

## Keys

Cemu's source holds secret keys of Nintendo's. `build.sh` zeroes those in
`console-keys.txt` before it compiles, and stops if one is in the result all the
same. The common key comes from the user's `keys.txt`; without it an encrypted
game says so. The others have no replacement: amiibo files, SpotPass files and
downloaded icons that are encrypted cannot be read. Make `omniemu.patch` from a
source whose keys are gone, or it would show them.

## Trying it without a game

`test/build.sh <folder>` makes a player without a window and `pattern.rpx`, a
Wii U program of our own that shows the buttons, sticks and touches that reach
it, plays a tone on each screen, and rumbles. `test/frontend.cpp` lists the
commands.

## Licence

Cemu is MPL-2.0, and so is what is added here. Whoever gets the core must be
able to get this source too. `cemu_libretro_libs/licenses` has the texts of Cemu
and of what is linked into it.
