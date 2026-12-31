# The PlayStation 2 core with the first GunCon and the EyeToy

[PCEE2](https://github.com/WizzardSK/pcee2-libretro), the libretro port of
PCSX2, has the USB gun GunCon 2 but not Namco's first GunCon, which goes into a
controller port. Some PlayStation 2 games take that one too, and Cocoto Funfair
takes nothing else.

It has PCSX2's EyeToy, too, but no way for a libretro frontend to give it pictures.

- `omniemu.patch` adds the gun, for the commit named in `build.sh`.
- `camera.patch` adds the camera and goes on top of the other.
- `build.sh <work folder>` fetches and builds everything and leaves
  `pcee2_libretro.dylib` in `<work folder>/out`. It needs Xcode, CMake and Ninja.

The core option `pcsx2_guncon` says where guns are plugged in: `disabled`,
`port1`, `port2` or `both`. The first player's gun is the first of them. The
trigger is Circle, A is Start and B is Cross, as on the real one.

The gun knows a single command. It must leave any other without an
acknowledgement: only then does the console's pad driver stop asking for a
configuration and report a gun. Where the beam is follows from where the game
puts its picture, less a delay found with Cocoto Funfair, which is right with
the calibration that game comes with. Other games can be calibrated in their own
menus. NTSC games are untried.

The core option `pcsx2_eyetoy` says where the EyeToy is plugged in: `disabled`,
`usb1` or `usb2`. It is off unless asked for, and `usb1` and `usb2` are where
GunCon 2 guns go too. The pictures come through the libretro camera interface as
raw frames, and only while the game looks. The EyeToy's own microphone hears
nothing.

PCSX2 is GPL-3.0-or-later, and so are the patches: whoever gets the core must be
able to get this source too.
