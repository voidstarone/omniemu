# OmniEmu

Copyright (C) 2026 Tom Lee

OmniEmu is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License, version 3, as published by the Free
Software Foundation. It is distributed in the hope that it will be useful, but
WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
FITNESS FOR A PARTICULAR PURPOSE. The license is in [LICENSE](LICENSE).

It covers everything here that names no other license, the TV and Android apps
included.

## Additional permission for cores

As an additional permission under section 7 of the GNU General Public License,
version 3, you may combine OmniEmu with emulator cores that it reaches through
the libretro interface (`libretro.h`), whatever their licenses, and convey the
result. The cores stay under their own licenses. You may remove this permission
from your own copies.

It is there because some cores, such as Gambatte, are under version 2 of the GNU
General Public License only, which does not go with version 3. It says nothing
for the makers of the cores: their terms hold for whoever passes their cores on.

## Work of others

| What | Where | License |
| --- | --- | --- |
| libretro API | `Sources/CLibretro/libretro.h` | MIT, in the file |
| CRT Hyllian | `Sources/OmniEmuPlayer/TubeShaders.swift` | MIT, `Sources/OmniEmuPlayer/Hyllian-LICENSE.txt` |
| OpenEmu, in part | Controls pane and setup assistant | BSD-3-Clause, `Sources/OmniEmu/Resources/OpenEmu-LICENSE.txt` |
| "Namco Arcade Gun" by Martoscar, converted | `Sources/OmniEmu/Resources/gun.obj` and its textures | CC BY 4.0, source in `gun.mtl` |
| MoltenVK | `Vendor/MoltenVK` | Apache-2.0, beside it |
| Sparkle | `Vendor/Sparkle` | MIT, beside it |
| three.js | `Scripts/gun-view/web/vendor` | MIT, beside it |
| Compatibility ratings of PCSX2, RPCS3, shadPS4, Cemu, Xenia Canary, xemu and MAME | `Scripts/compatibility`, `Sources/OmniEmu/Resources/compatibility-*.tsv` | their projects and players |
| Changes to emulators | `Scripts/*-core` | the license of the emulator each one changes |

Names of consoles, games and companies belong to their owners, who have nothing
to do with OmniEmu.
