"""Builds the arcade motorcycle handlebars as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_handlebars.py \
        -- Sources/OmniEmu/Resources/pad_arcade_handlebars.usdz

Modelled on photos of the upright Hang-On cabinet: a black dash under a tilted
silver instrument panel with two gauges, the round yellow start button in its
middle, and clip-on bars that point down and toward the rider, with the throttle
and the brake lever on the right. Nothing is printed on it. The numbered buttons
flank the start button.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cabinetkit import (  # noqa: E402
    BLACK, RUBBER, STEEL, block, curve_through, named_button, numbered_button, tube,
)
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import plate, rounded_box, strokes  # noqa: E402
from partskit import lathe  # noqa: E402
from segakit import mark  # noqa: E402
from tracekit import rounded  # noqa: E402

SILVER = ("binnacle", (0.4, 0.41, 0.42), 0.35)
NEEDLE = ("needle", (0.85, 0.2, 0.02), 0.4)
DASH_FRONT = 0.0
# The way a bar runs from its clamp to its end, for the right one.
BAR_START, BAR_END = np.array((14.5, 0.8, -1.2)), np.array((26.5, -3.5, 8.5))


def along(share, side=1, offset=(0, 0, 0)):
    x, y, z = BAR_START + (BAR_END - BAR_START) * share + np.array(offset)
    return side * x, y, z


def build_dash():
    outline = rounded([(-11, 5), (-13.5, 2.5), (-13, -5.5), (-7, -8.5), (7, -8.5), (13, -5.5), (13.5, 2.5), (11, 5)], 1.6)
    dash = block("dash", outline, -7, DASH_FRONT, BLACK, 0.9, 0.14, 10_000)
    numbered = ((1, -9.2, 1.2), (2, -5.3, 1.2), (3, -7.2, -2.8), (4, 5.3, 1.2), (5, 9.2, 1.2), (6, 7.2, -2.8))
    for number, x, y in numbered:
        numbered_button(number, x, y, DASH_FRONT, 1.6)
    named_button("start", 0, 1.4, DASH_FRONT, dash, 1.7)
    named_button("coin", 0, -4.3, DASH_FRONT, dash, 1.4)
    tube([(0, -6, -3.5), (0, -16, -3.5)], 2.2, "post", BLACK)
    block("post_foot", rounded_box(-6, -17.5, 6, -15.5, 0.6), -8, 0.5, BLACK, 0.4, 0.14, 2_000)


def build_binnacle():
    outline = rounded([(-9.2, 5.4), (9.2, 5.4), (8.4, 13), (-8.4, 13)], 1.3)
    shell = block("binnacle", outline, -6, -1.2, BLACK, 0.8, 0.14, 6_000)
    inner = rounded([(-8.2, 6.2), (8.2, 6.2), (7.5, 12.2), (-7.5, 12.2)], 0.8)
    panel = finish(plate([inner], -1.6, -1.05, 0.08), "instrument_panel", SILVER, shell)
    for index, x in enumerate((-3.8, 3.8)):
        y, r = 9.2, 2.55
        ring = [(r + 0.3, 0), (r + 0.3, 0.3), (r + 0.1, 0.4), (r, 0.3), (r, 0.12), (0.02, 0.12)]
        face = finish(lathe(ring, x, y, -1.05, 48), f"gauge_{index}", RUBBER, panel)
        ticks = []
        for a in np.radians(np.arange(-45, 226, 27)):
            c, s = math.cos(a), math.sin(a)
            ticks += strokes([(x + 0.7 * r * c, y + 0.7 * r * s), (x + 0.92 * r * c, y + 0.92 * r * s)], 0.13)
        mark(ticks, f"ticks_{index}", SILVER, face)
        mark(strokes([(x, y), (x - 1.5, y - 0.9)], 0.2), f"needle_{index}", NEEDLE, face)


def build_bars():
    left, right = along(0, -1), along(0)
    bars = tube([left, (-11, 1.4, -3.2), (11, 1.4, -3.2), right], 0.95, "bars", STEEL)
    for side, label in ((-1, "left"), (1, "right")):
        tube([along(0, side), along(1, side)], 0.8, f"bar_{label}", STEEL, bars)
        tube([along(0.12, side), along(0.27, side)], 1.75, f"clamp_{label}", BLACK, bars)
        tube([along(1.0, side), along(1.06, side)], 1.55, f"weight_{label}", STEEL, bars)
        grip = None
        if side > 0:
            grip = tube([along(0.36), along(0.99)], 1.35, "throttle", RUBBER)
        else:
            tube([along(0.36, side), along(0.99, side)], 1.35, "grip_left", RUBBER, bars)
        for index, share in enumerate(np.linspace(0.42, 0.94, 9)):
            tube([along(share, side), along(share + 0.018, side)], 1.46, f"rib_{label}_{index}", RUBBER, grip or bars)
    # In front of the fingers, which is the far side of the bar.
    lever = curve_through([along(0.2, 1, (0, 0.8, -0.8)), along(0.34, 1, (0.4, 1.9, -2.6)),
                           along(0.65, 1, (0.4, 2.3, -3.0)), along(0.98, 1, (0.4, 2.7, -2.5))])
    tube(lever, 0.5, "brake_lever", STEEL)


def main():
    start_empty_scene()
    build_dash()
    build_binnacle()
    build_bars()
    export(output_path(), root="pad")


main()
