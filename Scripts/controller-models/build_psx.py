"""Builds the original grey PlayStation pad (SCPH-1080) as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_psx.py \
        -- Sources/OmniEmu/Resources/pad_psx.usdz

Layout is traced from a photo through a fitted camera. Logos are left off.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dualshock as pad  # noqa: E402
from modelkit import disc, export, finish, output_path, start_empty_scene  # noqa: E402
from mathutils import Vector  # noqa: E402

SHELL = ("shell", (0.36, 0.345, 0.345), 0.5)
GROOVE = ("groove", (0.22, 0.21, 0.21), 0.6)
KEY = ("key", (0.022, 0.023, 0.026), 0.35)
PRINT = ("print", (0.03, 0.03, 0.035), 0.5)
CABLE = ("cable", (0.035, 0.035, 0.035), 0.5)

LAYOUT = pad.Shell(
    spacing=4.32, bar_top=pad.POD_Y + 1.95, bar_bottom=pad.POD_Y - 1.85,
    tip=(6.1, -3.0, -2.75), tip_radius=1.78, sticks=False,
)


def main():
    start_empty_scene()
    plate = pad.build_shell(LAYOUT, SHELL)
    pad.build_pod_faces(LAYOUT, KEY, KEY, GROOVE)
    pad.build_select_start(plate, pad.POD_Y - 0.95, 0.93, KEY, PRINT, -0.6)
    pad.build_shoulders(LAYOUT, KEY, GROOVE)
    finish(disc(0, LAYOUT.bar_top + 0.3, 0, 0.27, 1.0, 0.05, normal=Vector((0, 1, 0))), "cable", CABLE)
    export(output_path(), root="pad")


main()
