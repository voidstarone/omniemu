# The Nintendo 64 core with both paks in player 1's controller

[Mupen64Plus-Next](https://github.com/libretro/mupen64plus-libretro-nx) puts one
pak into each controller for the whole game, as the console did. With the
Controller Pak in the first one, for saves, that controller never rumbles.

`omniemu.patch` adds a pak that is both, for the commit named in `build.sh`.
Games address the two apart, so whichever a game looks for answers, and nothing
meant for the motor gets into the saves. It also lets the bundled libpng and
zlib build with today's macOS SDK.

- `build.sh <work folder>` fetches, tests and builds everything and leaves
  `mupen64plus_next_libretro.dylib` in `<work folder>/out`. It needs Xcode.
- `dualpak_test.c` looks for the paks as Nintendo's library does.

The core option `mupen64plus-pak1-rumble`, `disabled` or `enabled`, counts while
`mupen64plus-pak1` is `memory`. The core plugs in both unless its database
says that a game does without one. The unchanged core does not know the option
and keeps to the Controller Pak. Saves and save states are the same in both.

A game that looks for a Controller Pak first and stops there when it finds one
still does not rumble.

Mupen64Plus is GPL-2.0-or-later, and so is the patch: whoever gets the core must
be able to get this source too.
