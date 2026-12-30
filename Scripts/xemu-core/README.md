# The OutRun 2 and Xbox cores

`omniemu.patch` applies to [xemu-libretro](https://github.com/Zer0one/xemu-libretro)
at `45e5b1c73c3494227a050b38f719530e8fd1d18a`. It

- adds the options `xemu_chihiro_link_cabinet` and `xemu_chihiro_link_port`,
  which link two copies over this Mac (the listener takes 127.0.0.1 only), and
  sets the game up as a linked cabinet on its first start;
- fixes a crash as the race starts: macOS has no `GL_DEPTH_STENCIL_TEXTURE_MODE`;
- draws filled shapes without geometry shaders on macOS, and reads the graphics
  registers without a lock: a race ran at a fifth of its speed before;
- adds `retro_omniemu_wheel_forces`, which tells what the motor in OutRun 2's
  steering wheel does, as libretro has only rumble.

The first and last points are about the arcade board. The other two are in the
graphics code that it shares with the Xbox, whose games need them as much:
upstream's own build stops with a failed assertion as OutRun 2's race starts.

Build it for Apple silicon as the project's own workflow does, with
`-Dlibretro_system=chihiro` for OutRun 2 or `-Dlibretro_system=xbox` for the
Xbox. Then run `collect.sh <checkout> <folder> [chihiro|xbox]` to gather the
core and its libraries.

A Mac with Homebrew's `glslang` needs one more step, or the core links to it
and runs on that Mac only (`collect.sh` refuses such a build). Set `CMAKE` to a
script that adds `-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew` when it configures;
the copy of `glslang` that comes with the project is then built in.

OmniEmu downloads the cores from its own releases `core-xemu-<build>` and
`core-xemu_chihiro-<build>`, each a zip with the core and its folder of
libraries at the top. Build in a folder whose path may be public: the core
holds the paths of its source files.
