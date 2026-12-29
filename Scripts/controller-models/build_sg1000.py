"""Builds the SG-1000's SJ-200 joystick and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_sg1000.py \
        -- Sources/OmniEmu/Resources/pad_sg1000.usdz

Traced from a three-quarter photo of the joystick after straightening its
face; the stick's height comes from the same photo. The logo is left off.
Units are centimetres.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import plate  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, smoothstep, subtract  # noqa: E402
from segakit import build_cable  # noqa: E402
from tracekit import Trace, box, clean, recenter, region, settle  # noqa: E402

SHELL = ("shell", (0.17, 0.165, 0.15), 0.5)
RED = ("button_red", (0.78, 0.07, 0.015), 0.35)
BLACK = ("black", (0.012, 0.012, 0.013), 0.45)
LABEL = ("label_black", (0.008, 0.008, 0.009), 0.3)
SILVER = ("label_white", (0.75, 0.76, 0.78), 0.35)

# The joystick is about 5 cm wide and 13 cm long.
px = Trace((330, 670), 84)

HALF_WIDTH, TOP, BOTTOM = 2.5, px(0, 112)[1], px(0, 1215)[1]
MIDDLE, HALF_LENGTH = (TOP + BOTTOM) / 2, (TOP - BOTTOM) / 2
FACE, BACK, PARTING = 1.2, -1.2, -0.35
STICK = (0.0, px(0, 575)[1])
DISH_RADIUS, FLAT_RADIUS, CUP_RADIUS, HOLE_RADIUS = px.length(163), px.length(140), px.length(102), px.length(76)
DISH_DEPTH = 0.17
# The fire buttons wrap the upper part of both long sides.
BUTTON_TOP, BUTTON_BOTTOM = px(0, 150)[1], px(0, 498)[1]


def shell(x, y, z):
    outline = region(box(0, MIDDLE, HALF_WIDTH, HALF_LENGTH, 0.28), x, y)
    # The lower half steps in a little under the seam.
    outline = outline + np.where(z < PARTING, 0.05, 0.03 * (z - PARTING))
    solid = intersect(intersect(outline, z - FACE, 0.3), BACK - z, 0.15)
    ring = np.hypot(x - STICK[0], y - STICK[1])
    floor = FACE - DISH_DEPTH * (1 - smoothstep(FLAT_RADIUS, DISH_RADIUS, ring))
    floor = floor - 0.35 * (1 - smoothstep(HOLE_RADIUS, CUP_RADIUS, ring))
    turn = np.arctan2(y - STICK[1], x - STICK[0])
    # Eight raised ticks around the dish.
    spoke = np.abs((turn / (np.pi / 4) + 0.5) % 1 - 0.5) * np.pi / 4 * ring
    tick = np.maximum(spoke - 0.03, np.abs(ring - (FLAT_RADIUS + CUP_RADIUS) / 2) - 0.17)
    solid = np.maximum(solid, z - floor - 0.035 * (tick < 0))
    solid = subtract(solid, np.maximum(ring - HOLE_RADIUS, 0.3 - z), 0.03)
    solid = subtract(solid, side_button(x, y, z) - 0.03)
    return subtract(solid, np.maximum(np.abs(z - PARTING) - 0.025, -outline - 0.08))


def side_button(x, y, z):
    """Both buttons: a slab with its lower end cut at a slant."""
    span = np.maximum(y - BUTTON_TOP, BUTTON_BOTTOM - 0.22 * (z + 1) - y)
    depth = np.maximum(z - 0.72, -0.95 - z)
    across = np.maximum(np.abs(x) - HALF_WIDTH - 0.24, HALF_WIDTH - 0.3 - np.abs(x))
    return intersect(intersect(span, depth, 0.06), across, 0.08)


def build_buttons():
    for side, name in ((-1, "button_1"), (1, "button_2")):
        low = (min(side * 2.1, side * 2.9), BUTTON_BOTTOM - 0.6, -1.1)
        high = (max(side * 2.1, side * 2.9), BUTTON_TOP + 0.15, 0.9)
        finish(clean(recenter(mesh_field(side_button, low, high, 0.04, 4_000))), name, RED)


def build_stick():
    """Rubber stick: a tapering neck under a round-ended grip."""
    base = FACE - DISH_DEPTH - 0.42
    profile = [
        (HOLE_RADIUS + 0.04, 0), (HOLE_RADIUS + 0.04, 0.1), (0.72, 0.17), (0.54, 0.3), (0.44, 0.55),
        (0.38, 1.0), (0.35, 1.6), (0.34, 2.15), (0.36, 2.3), (0.47, 2.42), (0.5, 2.55), (0.5, 3.0),
        (0.5, 3.35), (0.47, 3.37), (0.47, 3.41), (0.5, 3.43), (0.5, 4.15), (0.47, 4.4), (0.38, 4.6),
        (0.22, 4.74), (0.02, 4.78),
    ]
    finish(lathe(profile, *STICK, base), "stick", BLACK)


def build_label():
    left, right = px(163, 0)[0], px(507, 0)[0]
    top, split, bottom = (px(0, y)[1] for y in (138, 214, 246))
    middle, half = (left + right) / 2, (right - left) / 2
    for name, upper, lower, spec in (("label_dark", top, split, LABEL), ("label_light", split, bottom, SILVER)):
        band = box(middle, (upper + lower) / 2, half, (upper - lower) / 2)
        finish(plate([band], FACE - 0.03, FACE + 0.015, 0.004, 1), name, spec)


def main():
    start_empty_scene()
    low, high = (-2.8, BOTTOM - 0.2, -1.4), (2.8, TOP + 0.2, 1.4)
    settle(finish(clean(mesh_field(shell, low, high, 0.04, 34_000)), "body", SHELL))
    build_label()
    build_buttons()
    build_stick()
    build_cable(-0.3, TOP - 0.05, 0.1, BLACK, radius=0.25)
    export(output_path(), root="pad")


main()
