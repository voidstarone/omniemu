"""Builds the black DualShock 3 as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_ps3.py \
        -- Sources/OmniEmu/Resources/pad_ps3.usdz

Layout is traced from photos through a fitted camera. Logos are left off,
so the PS button is a plain dome lettered PS.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dualshock as pad  # noqa: E402
from modelkit import export, finish, output_path, slab, start_empty_scene  # noqa: E402
from partskit import surface_z  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve  # noqa: E402
from sonykit import print_text, round_button  # noqa: E402

SHELL = ("shell", (0.016, 0.016, 0.017), 0.5)
GROOVE = ("groove", (0.045, 0.045, 0.048), 0.5)
KEY = ("key", (0.035, 0.035, 0.038), 0.55)
GLOSS = ("gloss", (0.02, 0.02, 0.022), 0.2)
RUBBER = ("rubber", (0.055, 0.055, 0.06), 0.8)
BALL = ("ball", (0.012, 0.012, 0.013), 0.35)
PRINT = ("print", (0.3, 0.3, 0.31), 0.5)
RECESS = ("recess", (0.004, 0.004, 0.004), 0.6)

LAYOUT = pad.Shell(
    spacing=4.6, bar_top=pad.POD_Y + 1.85, bar_bottom=pad.POD_Y - 2.75,
    tip=(6.4, -3.0, -2.65), tip_radius=1.72, sticks=True,
)

# Trigger seen from the side as (z, y): convex, falling away to a lip
# behind the pad.
TRIGGER_PROFILE = smooth_curve([
    (-0.85, pad.TAB_TOP - 0.3), (-0.88, pad.TAB_TOP + 0.08), (-1.15, pad.TAB_TOP + 0.24),
    (-1.65, pad.TAB_TOP + 0.24), (-2.15, pad.TAB_TOP + 0.12), (-2.55, pad.TAB_TOP + 0.02),
    (-2.85, pad.TAB_TOP - 0.02), (-2.85, pad.TAB_TOP - 0.2), (-2.4, pad.TAB_TOP - 0.45),
    (-1.9, pad.TAB_TOP - 0.75), (-1.3, pad.TAB_TOP - 0.85),
])


def build_trigger(side, suffix, x):
    def lever(px, py, pz):
        profile = polygon_distance(TRIGGER_PROFILE, *np.broadcast_arrays(pz, py))
        flare = 1.0 + 0.12 * np.clip(-pz - 1.2, 0, 1.6)
        return intersect(profile, np.abs(px - x) - flare, 0.16)

    low, high = (x - 1.4, pad.TAB_TOP - 1, -3.1), (x + 1.4, pad.TAB_TOP + 0.8, -0.8)
    cap = finish(mesh_field(lever, low, high, 0.05, 2_500), f"trigger_{suffix}", KEY)
    print_text("2", f"legend_trigger_{suffix}", x, pad.TAB_TOP + 0.245, -1.45, 0.36, GROOVE, cap, (-1, 0, 0), (0, 0.05, 1))


def build_connector():
    """The USB socket and the four player lamps on the top edge."""
    y = LAYOUT.bar_top
    finish(slab(0, y, 0.0, (0.95, 0.04, 0.42), 0.015), "usb_socket", RECESS)
    for index in range(4):
        finish(slab(-1.3 - index * 0.42, y, 0.3, (0.13, 0.04, 0.13), 0.01), f"lamp_{index + 1}", RECESS)


def main():
    start_empty_scene()
    plate = pad.build_shell(LAYOUT, SHELL)
    pad.build_pod_faces(LAYOUT, KEY, GLOSS, GROOVE)
    pad.build_select_start(plate, pad.POD_Y - 0.02, 1.36, KEY, PRINT, 0.5)
    z = surface_z([plate], 0, pad.POD_Y - 1)
    home = round_button("button_ps", 0, pad.POD_Y - 1, z, 0.5, 0.12, GLOSS, edge=0.05)
    print_text("PS", "legend_button_ps", 0, pad.POD_Y - 1, z + 0.12, 0.42, PRINT, home)
    pad.build_sticks(BALL, RUBBER)
    pad.build_shoulders(LAYOUT, KEY, GROOVE, build_trigger)
    build_connector()
    export(output_path(), root="pad")


main()
