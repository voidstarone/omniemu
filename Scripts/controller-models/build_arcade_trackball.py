"""Builds the arcade panel with a trackball in place of the joystick, as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_trackball.py \
        -- Sources/OmniEmu/Resources/pad_arcade_trackball.usdz

The ball is the usual three inches across. Photos of Missile Command and
Centipede cabinets show about a third of it above the panel, its ivory
colour and the dark mounting ring around it.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import TOP, build_buttons, build_case  # noqa: E402
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402

IVORY = ("trackball_ivory", (0.83, 0.74, 0.52), 0.16)
RING = ("trackball_ring", (0.012, 0.012, 0.014), 0.3)
GAP = ("trackball_gap", (0.003, 0.003, 0.003), 0.8)

BALL = (-8.2, -0.4)
RADIUS = 3.81
OPENING = 3.6


def build_trackball():
    # The ball fills the opening at the height of the panel.
    sunk = math.sqrt(RADIUS**2 - OPENING**2)
    low = math.asin(sunk / RADIUS)
    ball = [
        (max(RADIUS * math.cos(a), 0.02), RADIUS * math.sin(a))
        for a in np.linspace(low - 0.12, math.pi / 2, 28)
    ]
    finish(lathe(ball, *BALL, TOP - sunk, 72), "trackball", IVORY)
    ring = [
        (4.45, -0.02), (4.45, 0.08), (4.38, 0.15), (OPENING + 0.22, 0.17), (OPENING + 0.12, 0.12),
        (OPENING + 0.1, 0.02),
    ]
    finish(lathe(ring, *BALL, TOP, 72), "trackball_ring", RING)
    gap = [(OPENING + 0.14, 0.0), (OPENING + 0.14, 0.03), (0.02, 0.03)]
    finish(lathe(gap, *BALL, TOP, 72), "trackball_gap", GAP)


def main():
    start_empty_scene()
    panel = build_case()
    build_trackball()
    build_buttons(panel)
    export(output_path(), root="pad")


main()
