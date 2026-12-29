# The OutRun 2 core

`omniemu.patch` applies to [xemu-libretro](https://github.com/Zer0one/xemu-libretro)
at `45e5b1c73c3494227a050b38f719530e8fd1d18a`. It

- adds the options `xemu_chihiro_link_cabinet` and `xemu_chihiro_link_port`,
  which link two copies over this Mac (the listener takes 127.0.0.1 only), and
  sets the game up as a linked cabinet on its first start;
- fixes a crash as the race starts: macOS has no `GL_DEPTH_STENCIL_TEXTURE_MODE`;
- draws filled shapes without geometry shaders on macOS, and reads the graphics
  registers without a lock: a race ran at a fifth of its speed before.

Build it for Apple silicon as the project's own workflow does, then run
`collect.sh <checkout> <folder>` to gather the core and its libraries.
