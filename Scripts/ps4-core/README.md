# The PlayStation 4 core

There is no libretro core of [shadPS4](https://github.com/shadps4-emu/shadPS4),
and it cannot be one: it is an x86_64 program, on Apple silicon too, and keeps
the PS4's memory at fixed addresses. So `core/shadps4_libretro.cpp` is a small
arm64 core that runs shadPS4 as a process of its own. The two share memory, laid
out in `shadps4/src/omniemu/link_layout.h`: finished pictures, sound, pads and
rumble.

- `shadps4/` holds the files added to shadPS4, `omniemu.patch` the changes to
  its own. Both are for the tag `v.0.22.0`. Without `OMNIEMU_LINK` in its
  environment, shadPS4 behaves as before.
- Linked, shadPS4 has no window and no Dock icon, and draws into images of its
  own. It pauses while the player does, and ends with it, even after a crash.
- `build.sh <work folder>` fetches shadPS4, builds both parts and leaves the
  core, with its folder of libraries, in `<work folder>/out`. The Vulkan driver
  comes from shadPS4's own release: building it needs LLVM.

Three core options reach shadPS4 through the shared memory at its start:
readbacks, FSR upscaling and the shader cache, which is on. They win over its
own settings file.

It needs macOS 26 and Rosetta. Games are folders with an `eboot.bin`; packages
(`.pkg`) have to be unpacked first. Settings, saves and the log are in
`Player/System/shadps4`. There are no save states.

shadPS4 is GPL-2.0-or-later, so whoever gets the core must be able to get this
source too.
