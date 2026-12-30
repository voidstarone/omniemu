"""Builds the arcade flight stick and throttle as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_flight_stick.py \
        -- Sources/OmniEmu/Resources/pad_arcade_flight_stick.usdz

Modelled on a photo of the After Burner cockpit: a white console with a cast
metal plate, out of which a ribbed neck curves up to a grip shaped like a D with
red buttons at its top, and a black throttle handle on a violet box at the left
hand. On the cabinet the throttle is beside the seat.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import RED  # noqa: E402
from cabinetkit import (  # noqa: E402
    BLACK, HOLE, RUBBER, STEEL, WHITE, block, curve_through, named_button, numbered_button, tube,
)
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import label_control, plate, rounded_box  # noqa: E402
from partskit import lathe  # noqa: E402
from segakit import mark, triangle  # noqa: E402
from tracekit import rounded  # noqa: E402

CONSOLE = ("console", (0.72, 0.72, 0.69), 0.4)
VIOLET = ("violet", (0.09, 0.045, 0.32), 0.35)
CAST = ("cast_metal", (0.2, 0.205, 0.2), 0.5)
GRIP = ("grip_metal", (0.45, 0.46, 0.46), 0.35)
FRONT = 0.0
STICK_X = -1.0
THROTTLE_X = -14.5


def build_console():
    outline = rounded([(-9.5, -9), (18.5, -9), (20, -4), (19, 9), (-9.5, 9)], 1.8)
    block("console", outline, -7, FRONT, CONSOLE, 0.9, 0.14, 9_000)
    x = STICK_X
    casting = finish(plate([rounded([(x - 6, -7.5), (x + 6, -7.5), (x + 6.6, 5), (x + 4.5, 7.5), (x - 4.5, 7.5), (x - 6.6, 5)], 1.4)],
                           FRONT - 0.3, FRONT + 0.4, 0.15), "casting", CAST)
    for index, (dx, y) in enumerate(((-5, -6.2), (5, -6.2), (-5.3, 4.8), (5.3, 4.8))):
        finish(lathe([(0.5, 0), (0.5, 0.15), (0.4, 0.22), (0.02, 0.22)], x + dx, y, FRONT + 0.4, 20), f"bolt_{index}", STEEL)
    ring = [(3.1, 0), (3.1, 0.5), (2.9, 0.7), (2.4, 0.7), (2.3, 0.1), (0.02, 0.1)]
    finish(lathe(ring, x, -2.2, FRONT + 0.4, 48), "socket", BLACK, casting)
    panel = finish(plate([rounded_box(7, -7.6, 17.8, 7.8, 0.8)], FRONT - 0.3, FRONT + 0.15, 0.08), "button_panel", BLACK)
    for index, number in enumerate((3, 4, 5, 6)):
        numbered_button(number, 10.1 + 4.6 * (index % 2), 1.2 - 4.6 * (index // 2), FRONT + 0.15, 1.75)
    for name, bx in (("coin", 10.1), ("start", 14.7)):
        named_button(name, bx, 5.9, FRONT + 0.15, panel, 1.35)


def build_stick():
    x, y, z = STICK_X, 3.6, 7.5
    # A D whose straight side is to the left, where the palm is.
    half_width, half_height = 2.9, 4.6
    bow = [(x - half_width + 0.9 + (2 * half_width - 0.9) * math.cos(a), y + half_height * math.sin(a), z)
           for a in np.linspace(-math.pi / 2, math.pi / 2, 28)]
    straight = [(x - half_width, y + half_height * s, z) for s in (0.8, 0.4, 0, -0.4, -0.8)]
    stick = tube(bow + straight, 1.0, "stick", GRIP, closed=True)
    grip = [(x - half_width, y + half_height * s, z) for s in (-0.6, 0.6)]
    tube(grip, 1.25, "grip", RUBBER, stick)
    neck = curve_through([(x, -2.2, 0.6), (x, -3.6, 3.0), (x, -3.4, 5.8), (x, y - half_height, z)], 7)
    tube(neck, 0.75, "neck", STEEL, stick)
    for index in range(1, len(neck) - 2, 2):
        tube([neck[index], tuple(np.add(neck[index], np.subtract(neck[index + 1], neck[index]) * 0.45))], 0.95,
             f"rib_{index}", STEEL, stick)
    for number, bx, by in ((1, x - 1.5, y + half_height - 0.1), (2, x + 1.1, y + half_height - 0.4)):
        cap = [(1.05, -0.5), (1.05, 0.7), (0.92, 0.88), (0.4, 0.96), (0.02, 0.97)]
        button = finish(lathe(cap, bx, by, z + 0.75, 32), f"button_{number}", RED)
        label_control(str(number), button, WHITE, (bx, by, z), 0.5, 0.85)


def build_throttle():
    x = THROTTLE_X
    box = block("throttle_box", rounded_box(x - 4, -9, x + 4, 9, 1.4), -7, FRONT, VIOLET, 0.9, 0.14, 5_000)
    gate = finish(plate([rounded_box(x - 2.2, -6.8, x + 2.2, 6.8, 0.6)], FRONT - 0.3, FRONT + 0.2, 0.08), "gate", BLACK, box)
    mark([rounded_box(x - 0.55, -5.2, x + 0.55, 5.2, 0.5)], "gate_slot", HOLE, gate)
    mark([triangle(x + 1.5, side * 5.4, 0.8, 90 * side) for side in (-1, 1)], "gate_arrows", WHITE, gate)
    throttle = tube([(x - 2.6, 0, 7), (x + 2.6, 0, 7)], 1.15, "throttle", RUBBER)
    tube([(x, 0, FRONT - 0.5), (x, 0, 6.8)], 0.6, "throttle_arm", STEEL, throttle)
    for side in (-1, 1):
        tube([(x + side * 2.6, 0, 7), (x + side * 3.0, 0, 7)], 1.3, f"throttle_end_{side + 1}", RUBBER, throttle)


def main():
    start_empty_scene()
    build_console()
    build_stick()
    build_throttle()
    export(output_path(), root="pad")


main()
