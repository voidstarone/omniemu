"""Builds a one-player arcade control panel and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade.py \
        -- Sources/Mamer/Resources/pad_arcade.usdz

Panel proportions and the curved button rows are measured from a photo of a
Sega arcade stick, scaled by its 30 mm buttons and 35 mm ball top; the same
layout is on Sega's cabinets. The panel faces the viewer and its housing gets
deeper toward the back, as on a cabinet.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, join, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field  # noqa: E402
from tracekit import box, clean, plate, print_on, region, settle  # noqa: E402

HOUSING = ("housing", (0.68, 0.68, 0.66), 0.45)
PANEL = ("panel", (0.028, 0.03, 0.036), 0.45)
RED = ("red", (0.72, 0.012, 0.015), 0.22)
YELLOW = ("yellow", (0.95, 0.55, 0.01), 0.22)
STEEL = ("steel", (0.5, 0.5, 0.52), 0.25)
BLACK = ("black", (0.01, 0.01, 0.011), 0.45)
PRINTING = ("printing", (0.8, 0.8, 0.78), 0.5)
FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"

PANEL_HALF = (14.2, 7.3)
HOUSING_HALF = (16.3, 9.5)
NEAR_DEPTH, FAR_DEPTH = 4.5, 7.5
TOP = 0.12

STICK = (-8.2, 0.55)
BALL_RADIUS, BALL_HEIGHT = 1.75, 5.1
COLUMNS = ((2.6, 0.0), (5.95, 1.9), (9.6, 1.9))
ROWS = (2.5, -1.15)
SMALL_BUTTONS = {"button_coin": (-3.75, 4.9, "COIN"), "button_start": (-0.55, 4.9, "START")}


def housing(x, y, z):
    walls = region(box(0, 0, *HOUSING_HALF, 1.3), x, y)
    # The sides flare out a little toward the base.
    walls = walls + 0.08 * np.minimum(z, 0) + 0.3
    depth = NEAR_DEPTH + (FAR_DEPTH - NEAR_DEPTH) * (y + HOUSING_HALF[1]) / (2 * HOUSING_HALF[1])
    return intersect(intersect(walls, z, 0.45), (-depth - z) * 0.98, 0.3)


def build_case():
    low, high = (-17.2, -10.4, -8.2), (17.2, 10.4, 0.3)
    settle(finish(clean(mesh_field(housing, low, high, 0.14, 16_000)), "body", HOUSING))
    panel = finish(plate([box(0, 0, *PANEL_HALF, 0.7)], TOP, 0.2, 0.04), "panel", PANEL)
    screws, slots = [], []
    for x, y in ((-13.3, 6.4), (13.3, 6.4), (-13.3, -6.4), (0, -6.4), (13.3, -6.4)):
        screws.append(lathe([(0.36, -0.05), (0.34, 0.05), (0.25, 0.09), (0.02, 0.1)], x, y, TOP, 24))
        slots.append(disc(x, y, TOP + 0.095, 0.13, 0.02, 0.004, segments=6))
    finish(join(screws), "screws", STEEL)
    finish(join(slots), "screw_sockets", BLACK)
    return panel


def build_stick():
    washer = [(1.95, -0.02), (1.95, 0.05), (1.9, 0.08), (0.62, 0.1), (0.02, 0.1)]
    finish(lathe(washer, *STICK, TOP), "stick_washer", BLACK)
    ball = [
        (max(BALL_RADIUS * math.cos(a), 0.02), BALL_RADIUS * math.sin(a))
        for a in np.linspace(-math.pi / 2, math.pi / 2, 25)
    ]
    ball = finish(lathe(ball, *STICK, TOP + BALL_HEIGHT, 64), "stick", RED)
    shaft = [(0.5, -BALL_HEIGHT + 0.1), (0.5, -BALL_RADIUS + 0.15)]
    finish(lathe(shaft, *STICK, TOP + BALL_HEIGHT, 32), "stick_shaft", STEEL, ball)


def build_button(name, x, y, rim_radius, spec):
    """Snap-in button: a rounded rim and a plunger with a softly domed top."""
    r = rim_radius
    bore = 0.72 * r
    rim = [
        (r, -0.02), (r, 0.1), (r - 0.06, 0.22), (r - 0.18, 0.29), (bore + 0.12, 0.3),
        (bore + 0.03, 0.27), (bore, 0.2), (bore, 0.05), (0.02, 0.05),
    ]
    finish(lathe(rim, x, y, TOP), f"rim_{name}", spec)
    p = bore - 0.04
    plunger = [(p, 0.06), (p, 0.48), (p - 0.04, 0.57), (p - 0.13, 0.63), (0.6 * p, 0.67), (0.02, 0.69)]
    finish(lathe(plunger, x, y, TOP), name, spec)


def build_buttons(panel):
    number = 0
    for row, base in enumerate(ROWS):
        for x, lift in COLUMNS:
            number += 1
            y = base + lift
            build_button(f"button_{number}", x, y, 1.72, RED)
            label_y = y + 2.25 if row == 0 else y - 2.25
            print_on(str(number), x, label_y, 0.85, panel, PRINTING, FONT)
    for name, (x, y, text) in SMALL_BUTTONS.items():
        build_button(name, x, y, 1.35, YELLOW)
        print_on(text, x, y - 1.85, 0.62, panel, PRINTING, FONT)


def main():
    start_empty_scene()
    panel = build_case()
    build_stick()
    build_buttons(panel)
    export(output_path(), root="pad")


main()
