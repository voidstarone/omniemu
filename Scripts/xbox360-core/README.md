# The Xbox 360 core

There is no libretro core of [Xenia](https://github.com/xenia-canary/xenia-canary),
the Xbox 360 emulator, and it cannot well be one: it keeps the console's memory
at fixed addresses, and cannot end a game without ending itself. So
`core/macxenos_libretro.cpp` is a small core that runs
[macXenos](https://github.com/bourbonicfisky/macXenos), Xenia's port to Apple
silicon and Metal, as a process of its own. The two share memory, laid out in
`macxenos/src/xenia/omniemu/link_layout.h`: finished pictures, sound, pads and
rumble.

- `macxenos/` holds the files added to macXenos: a second program beside its
  app, without a window or a Dock icon. `omniemu.patch` has the changes to its
  own files, mostly so that Metal can draw into the shared pictures. Both are
  for commit `8e42b91a`, version 1.5.
- The program pauses while the player does, and ends with it, even after a
  crash. A game that starts another one, as compilations do, stays in the same
  process.
- `build.sh <work folder>` fetches macXenos, builds both parts and leaves the
  core, with its folder of libraries, in `<work folder>/out`. It needs Xcode
  with its Metal toolchain, CMake, Ninja, Python 3 and 5 GB, and uses
  `JOBS` processors, 8 if unset.

It needs Apple silicon and macOS 15, as macXenos does, but no system files.
Games are disc images (`.iso`, `.zar`), downloaded packages without an
extension, or folders with a `default.xex`. The next disc of a game is found
beside the first one when their names differ only in `(Disc 1)`, `(Disc 2)`.

Settings, caches and the log are in `macxenos` in the system folder. Profiles,
saved games and downloads are in `macxenos/content` in the save folder. There is
a profile for each of the four players, signed in when their pad is first used.
There are no save states: macXenos calls its own unsafe.

macXenos is under the BSD 3-Clause licence. FFmpeg, libmspack and libusb inside
it are under the LGPL 2.1, so whoever gets the core must be able to get the
source and build it again. All licences are in `licenses` in the folder of
libraries. The headers of
Apple's converter are under the Apache License 2.0.

`libmetalirconverter.dylib` is Apple's own binary, and not in the core. Its
agreement makes whoever passes it on answer for claims against Apple. The user
installs it from <https://developer.apple.com/metal/shader-converter/>; OmniEmu
copies it from `/usr/local/lib` to `<system folder>/macxenos`, and the core loads
it only with Apple's signature.

The program is signed with the entitlements it needs under the hardened runtime:
`allow-jit`, and `allow-dyld-environment-variables` to find that library. A core
signed for notarization must have its own libraries signed by the same team, or
`disable-library-validation`.

## Keys

macXenos's source holds secret keys of Microsoft's. `build.sh` zeroes those in
`console-keys.txt` before it compiles, and stops if one is in the result all the
same. Retail games need the console's key in `<system folder>/macxenos/keys.txt`,
32 hexadecimal digits on a line; without it they say so. Profiles copied from a
real console cannot be read. Make `omniemu.patch` from a source whose keys are
gone, or it would show them.
