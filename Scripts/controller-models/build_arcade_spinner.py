"""Builds the arcade panel with a spinner beside the joystick, as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_spinner.py \
        -- Sources/OmniEmu/Resources/pad_arcade_spinner.usdz

The knob's shape follows a photo of an aluminium spinner on a home cabinet:
a thin flange, a neck with a set screw and a wider, softly domed cap. Its
size comes from the 30 mm buttons beside it.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import BLACK, TOP, build_buttons, build_case, build_stick  # noqa: E402
from mathutils import Vector  # noqa: E402
from modelkit import disc, export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402

ALUMINUM = ("spinner_aluminum", (0.36, 0.37, 0.39), 0.3)

# Between the joystick and the buttons, below where the ball top hides it.
SPINNER = (-1.9, -4.5)
CAP, NECK, FLANGE = 1.65, 1.15, 1.85


def build_spinner():
    knob = [
        (FLANGE, 0.0), (FLANGE, 0.16), (FLANGE - 0.06, 0.22), (NECK + 0.06, 0.24), (NECK, 0.3),
        (NECK, 1.08), (CAP - 0.05, 1.1), (CAP, 1.15), (CAP, 1.78), (CAP - 0.05, 1.8), (CAP - 0.05, 1.84), (CAP, 1.86), (CAP - 0.04, 1.95),
        (CAP - 0.2, 2.1), (CAP - 0.5, 2.25), (0.6, 2.36), (0.02, 2.4),
    ]
    cap = finish(lathe(knob, *SPINNER, TOP, 72), "spinner", ALUMINUM)
    x, y = SPINNER
    screw = disc(x, y - NECK, TOP + 0.68, 0.15, 0.05, 0.005, Vector((0, -1, 0)), 20)
    finish(screw, "spinner_screw", BLACK, cap)
    shadow = [(FLANGE + 0.12, -0.02), (FLANGE + 0.12, 0.012), (0.02, 0.012)]
    finish(lathe(shadow, *SPINNER, TOP), "spinner_washer", BLACK)


def main():
    start_empty_scene()
    panel = build_case()
    build_stick()
    build_spinner()
    build_buttons(panel)
    export(output_path(), root="pad")


main()
