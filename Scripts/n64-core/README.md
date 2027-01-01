# The Nintendo 64 core with both paks in player 1's controller, drawn by the GPU

[Mupen64Plus-Next](https://github.com/libretro/mupen64plus-libretro-nx) puts one
pak into each controller for the whole game, as the console did. With the
Controller Pak in the first one, for saves, that controller never rumbles.

`omniemu.patch` adds a pak that is both, for the commit named in `build.sh`.
Games address the two apart, so whichever a game looks for answers, and nothing
meant for the motor gets into the saves. It also lets the bundled libpng and
zlib build with today's macOS SDK.

It makes GLideN64 draw on macOS, too: every rectangle was refused, the finished
picture among them, because an array of vertices was turned on without its data.
libretro's build therefore needs Angrylion on a Mac, which draws on the CPU.

Ours holds nothing that does not go with GLideN64's license, version 2 of the
GPL: no Angrylion, no paraLLEl and no xBRZ filter. Asked for Angrylion, it draws
with GLideN64, so the same options fit both builds. Save states do, too.

- `build.sh <work folder>` fetches, tests and builds everything and leaves
  `mupen64plus_next_libretro.dylib` in `<work folder>/out`. It needs Xcode.
- `dualpak_test.c` looks for the paks as Nintendo's library does.

The core option `mupen64plus-pak1-rumble`, `disabled` or `enabled`, counts while
`mupen64plus-pak1` is `memory`. The core plugs in both unless its database says
that a game does without one, or that the Controller Pak is the only place for
its saves. Super Bowling is one of those: it looks for the motor first and then
refuses to save. They keep to the Controller Pak and do not rumble for player 1.
The unchanged core does not know the option and always does so. Saves and save
states are the same in both.

Mupen64Plus is GPL-2.0-or-later, and so is the patch; with GLideN64 in it, the
core as a whole is under version 2. Whoever gets it must be able to get this
source too.
