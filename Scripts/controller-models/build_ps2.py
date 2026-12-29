"""Builds the black DualShock 2 as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_ps2.py \
        -- Sources/OmniEmu/Resources/pad_ps2.usdz

Layout is traced from photos through a fitted camera. Logos are left off.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dualshock as pad  # noqa: E402
from mathutils import Vector  # noqa: E402
from modelkit import disc, export, finish, output_path, slab, start_empty_scene  # noqa: E402
from partskit import surface_z  # noqa: E402
from sonykit import key, print_text  # noqa: E402

SHELL = ("shell", (0.016, 0.016, 0.018), 0.38)
GROOVE = ("groove", (0.05, 0.05, 0.055), 0.4)
KEY = ("key", (0.075, 0.075, 0.085), 0.4)
BUTTON = ("button", (0.045, 0.045, 0.052), 0.35)
RUBBER = ("rubber", (0.06, 0.06, 0.065), 0.8)
BALL = ("ball", (0.012, 0.012, 0.013), 0.3)
PRINT = ("print", (0.42, 0.42, 0.44), 0.5)
RECESS = ("recess", (0.004, 0.004, 0.004), 0.6)
LAMP = ("lamp", (0.16, 0.05, 0.04), 0.3)
CABLE = ("cable", (0.012, 0.012, 0.012), 0.5)

LAYOUT = pad.Shell(
    spacing=4.55, bar_top=pad.POD_Y + 1.9, bar_bottom=pad.POD_Y - 2.8,
    tip=(6.3, -3.0, -2.6), tip_radius=1.72, sticks=True,
)
ANALOG_Y, LAMP_Y = pad.POD_Y - 1.55, pad.POD_Y - 2.18


def build_analog(plate):
    z = surface_z([plate], 0, ANALOG_Y)
    finish(slab(0.06, ANALOG_Y, z, (0.92, 0.5, 0.03), 0.01), "analog_recess", RECESS)
    outline = [(x, ANALOG_Y + y) for x, y in ((0.34, 0.19), (-0.34, 0.19), (-0.34, -0.19), (0.34, -0.19))]
    key(outline, z, 0.13, "button_analog", KEY, edge=0.05, triangles=700)
    print_text("ANALOG", "label_analog", 0, ANALOG_Y + 0.5, z, 0.38, PRINT)
    finish(slab(0, LAMP_Y, z, (0.6, 0.24, 0.03), 0.01), "lamp_recess", RECESS)
    finish(slab(0, LAMP_Y, z + 0.015, (0.46, 0.13, 0.03), 0.01), "lamp", LAMP)


def main():
    start_empty_scene()
    plate = pad.build_shell(LAYOUT, SHELL)
    pad.build_pod_faces(LAYOUT, KEY, BUTTON, GROOVE)
    pad.build_select_start(plate, pad.POD_Y, 1.36, KEY, PRINT, -0.55)
    build_analog(plate)
    pad.build_sticks(BALL, RUBBER)
    pad.build_shoulders(LAYOUT, KEY, GROOVE)
    finish(disc(0, LAYOUT.bar_top + 0.3, 0, 0.27, 1.0, 0.05, normal=Vector((0, 1, 0))), "cable", CABLE)
    export(output_path(), root="pad")


main()
