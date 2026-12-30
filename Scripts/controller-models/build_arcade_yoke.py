"""Builds the arcade flight yoke as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_yoke.py \
        -- Sources/OmniEmu/Resources/pad_arcade_yoke.usdz

Modelled on a photo of the yoke of Atari's Star Wars cabinet: a black box with a
speckled grey panel between turquoise stripes, and a moulded grip on a stub at
each side with a round thumb button near the top and a trigger on the far side.
The maker's name is left out. The foot, with Start and Coin, stands in for the
cabinet's panel.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import RED  # noqa: E402
from cabinetkit import BLACK, RUBBER, WHITE, block, named_button, tube  # noqa: E402
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import plate, rounded_box, strokes  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field  # noqa: E402
from segakit import mark, write  # noqa: E402
from tracekit import settle  # noqa: E402

GREY = ("speckle", (0.2, 0.2, 0.18), 0.6)
TURQUOISE = ("turquoise", (0.0, 0.33, 0.38), 0.45)
BRASS = ("brass", (0.5, 0.27, 0.1), 0.35)
CAP = ("cap", (0.05, 0.05, 0.055), 0.25)
GRIP_X = 10.2
FRONT = 0.0


def build_box():
    yoke = block("yoke", rounded_box(-5.4, -5, 5.4, 5, 0.5), -13, FRONT, BLACK, 0.35, 0.12, 6_000)
    face = finish(plate([rounded_box(-5, -4.6, 5, 4.6, 0.3)], FRONT - 0.1, FRONT + 0.08, 0.03), "face", BLACK, yoke)
    mark([rounded_box(side * 4.35 - 0.17, -4.4, side * 4.35 + 0.17, 4.4, 0.02) for side in (-1, 1)],
         "stripes", TURQUOISE, face)
    mark([rounded_box(-3.6, -4.1, 3.6, 4.1, 0.2)], "speckle", GREY, face)
    screen = finish(plate([rounded_box(-2.7, -2.2, 2.7, 1.9, 0.15)], FRONT, FRONT + 0.14, 0.02), "emblem", BLACK, yoke)
    mark(strokes([(-2.4, -1.9), (2.4, -1.9), (2.4, 1.6), (-2.4, 1.6)], 0.2, closed=True), "frame", TURQUOISE, screen)
    mark([rounded_box(-1.7, -1.2, -0.25, -0.7, 0.05), rounded_box(0.25, -1.2, 1.7, -0.7, 0.05)], "lamps", RED, screen)
    # The same panel runs over the top.
    for name, half, spec, lift in (("top_speckle", 3.6, GREY, 0.06),):
        block(name, rounded_box(-half, 4.9, half, 5 + lift, 0.02), -12, -1, spec, 0.01, 0.12, 400, parent=yoke)
    for side in (-1, 1):
        x = side * 4.35
        block(f"top_stripe_{side + 1}", rounded_box(x - 0.17, 4.9, x + 0.17, 5.06, 0.02), -12.5, -0.4, TURQUOISE,
              0.01, 0.08, 300, parent=yoke)
    return yoke


def build_grip(side, thumb, trigger, yoke):
    cx = side * GRIP_X

    def grip(x, y, z):
        # Leaning outward and away at the top, thicker where the palm rests.
        dx, dz = (x - cx) * side - 0.09 * y, z + 4.6 + 0.16 * y
        palm = 0.35 * np.exp(-((y + 1.0) / 3.0) ** 2)
        profile = intersect(np.abs(dx) - 1.75, np.abs(dz) - 2.7 - palm, 1.2)
        body = intersect(profile, np.abs(y) - 6.2, 0.9)
        seam = 0.07 * np.exp(-((dx / 0.07) ** 2))
        return body + seam

    low, high = (cx - 3, -6.6, -9.3), (cx + 3, 6.6, -0.2)
    settle(finish(mesh_field(grip, low, high, 0.09, 9_000), f"grip_{thumb}", RUBBER, yoke))
    tube([(side * 5.2, 0, -5), (side * 8.8, 0, -5)], 1.45, f"stub_{thumb}", RUBBER, yoke)
    tube([(side * 5.3, 0, -5), (side * 6.0, 0, -5)], 1.7, f"collar_{thumb}", BRASS, yoke)
    x, y = cx + side * 0.3, 3.7
    cap = [(0.95, -1), (0.95, 0.45), (0.85, 0.6), (0.5, 0.68), (0.02, 0.7)]
    button = finish(lathe(cap, x, y, -2.45, 36), f"button_{thumb}", CAP)
    write(str(thumb), x, y, 0.45, 0.75, WHITE, button)

    def blade(x, y, z):
        curve = -7.95 - 0.16 * y - 0.3 * ((y - 2.4) / 1.6) ** 2
        return intersect(intersect(np.abs(x - cx - side * 0.2) - 0.75, np.abs(y - 2.4) - 1.7, 0.3),
                         np.abs(z - curve) - 0.75, 0.3)

    finish(mesh_field(blade, (cx - 1.5, 0.4, -10.8), (cx + 1.5, 4.4, -6.5), 0.07, 1_500), f"button_{trigger}", CAP)


def build_foot():
    tube([(0, -4, -7), (0, -11, -7)], 2.4, "column", BLACK)
    front = -1.5
    foot = block("foot", rounded_box(-9, -16.5, 9, -9.5, 0.8), -13, front, BLACK, 0.5, 0.14, 4_000)
    for name, x in (("coin", -4.2), ("start", 4.2)):
        named_button(name, x, -12.4, front, foot, 1.6)


def main():
    start_empty_scene()
    yoke = build_box()
    build_grip(-1, 2, 1, yoke)
    build_grip(1, 3, 4, yoke)
    build_foot()
    export(output_path(), root="pad")


main()
