"""Builds the original black PSP (PSP-1000) as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_psp.py \
        -- Sources/OmniEmu/Resources/pad_psp.usdz

Outline and controls are traced from a photo through a camera fitted to the
9.52 x 5.39 cm screen, whose centre is the origin. Logos are left off.
"""

import math
import os
import sys

import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, join, output_path, slab, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, subtract  # noqa: E402
from sonykit import (  # noqa: E402
    DIRECTIONS, arrow, circle, dots, dpad_keys, face_buttons, flatten_shading, key, open_curve, print_text,
    round_button, shifted, stroke,
)

BLACK = ("shell", (0.012, 0.012, 0.013), 0.14)
MATTE = ("shell_back", (0.02, 0.02, 0.022), 0.5)
SILVER = ("band", (0.5, 0.51, 0.53), 0.3)
CLEAR = ("clear", (0.62, 0.65, 0.68), 0.12)
KEY = ("key", (0.022, 0.022, 0.024), 0.22)
RUBBER = ("rubber", (0.04, 0.04, 0.043), 0.8)
SCREEN = ("screen", (0.11, 0.115, 0.12), 0.15)
RECESS = ("recess", (0.002, 0.002, 0.002), 0.6)
LINE = ("line", (0.05, 0.05, 0.055), 0.4)
PRINT = ("print", (0.55, 0.56, 0.58), 0.5)
GREEN = ("legend_green", (0.08, 0.6, 0.4), 0.5)
YELLOW = ("power_socket", (0.9, 0.62, 0.02), 0.4)

FACE, BACK = 1.05, -1.1
BAND_Z = 0.1
DPAD, FACE_BUTTONS, NUB = (-6.5, 0.14), (6.45, 0.1), (-6.49, -2.02)
STRIP_Y = -3.22

LOBE = open_curve([
    (6.05, 2.72), (6.9, 2.66), (7.45, 2.45), (8.05, 1.55), (8.42, 0.4), (8.44, -0.8), (8.1, -2.2),
    (7.62, -3.0), (7.2, -3.34),
])
RIGHT_SIDE = [(5.45, 3.24), (5.62, 3.18), (5.85, 2.82)] + LOBE + [(6.0, -3.42), (5.75, -3.52), (5.4, -3.98)]
OUTLINE = np.array(RIGHT_SIDE + [(-x, y) for x, y in reversed(RIGHT_SIDE)])


def outline(x, y):
    return polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]


def front(x, y, z):
    solid = intersect(outline(x, y), z - FACE, 0.28)
    cuts = np.hypot(x - NUB[0], y - NUB[1]) - 0.68
    solid = subtract(solid, np.maximum(cuts, FACE - 0.22 - z), 0.08)
    return intersect(solid, 0.5 - z, 0.06)


def band(x, y, z):
    return intersect(outline(x, y) + 0.05, np.abs(z - BAND_Z) - 0.36, 0.03)


def back(x, y, z):
    return np.maximum(intersect(outline(x, y) + 0.1, BACK - z, 0.75), z - BAND_Z + 0.4)


def shoulder(side):
    """Clear bumper wrapped around the top corner of a lobe."""

    def solid(x, y, z):
        shape = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None] - 0.24
        corner = np.maximum(6.0 - side * x, 2.0 - y)
        return intersect(intersect(shape, np.abs(z - BAND_Z) - 0.4, 0.14), corner, 0.12)

    return solid


def build_body():
    low, high = (-8.7, -4.2, -1.3), (8.7, 3.5, 1.3)
    flatten_shading(finish(mesh_field(front, low, high, 0.06, 16_000), "body", BLACK))
    finish(mesh_field(band, low, high, 0.08, 5_000), "band", SILVER)
    flatten_shading(finish(mesh_field(back, low, high, 0.08, 6_000), "body_back", MATTE))
    for side, suffix in ((-1, "left"), (1, "right")):
        box = (min(side * 5.6, side * 8.9), 1.3, -0.6), (max(side * 5.6, side * 8.9), 3.3, 0.6)
        finish(mesh_field(shoulder(side), *box, 0.05, 2_500), f"shoulder_{suffix}", CLEAR)
    toward_back = Vector((0, 0, -1))
    finish(disc(0, 0, BACK, 2.65, 0.08, 0.02, toward_back, 64), "disc_door_ring", SILVER)
    finish(disc(0, 0, BACK, 1.85, 0.1, 0.02, toward_back, 64), "disc_door", MATTE)
    seams = [slab(side * 3.8, -0.35, BACK - 0.002, (0.05, 5.6, 0.02), 0.005) for side in (-1, 1)]
    finish(join(seams), "disc_door_seams", RECESS)


def build_screen():
    finish(slab(0, 0, FACE, (9.62, 5.49, 0.02), 0.004), "screen_edge", RECESS)
    finish(slab(0, 0, FACE + 0.006, (9.52, 5.39, 0.02), 0.004), "screen", SCREEN)
    holes = [
        (column * 0.17 + (row % 2) * 0.085, 2.96 - row * 0.08) for row in range(3) for column in range(-31, 31)
    ]
    finish(dots(holes, 0.03, FACE), "speaker_holes", RECESS)


def build_pads():
    rings = [stroke(circle(1.27, 64), 0.025, *DPAD, FACE), stroke(circle(0.98, 64), 0.025, *FACE_BUTTONS, FACE)]
    finish(join(rings), "rings", LINE)
    keys = dpad_keys(*DPAD, FACE, 0.26, 1.2, 0.46, 0.2, KEY, shoulder=0.38, slope=0)
    for name, (dx, dy) in DIRECTIONS.items():
        mark = stroke(arrow(0.12, (dx, dy)), 0.025, DPAD[0] + dx * 0.84, DPAD[1] + dy * 0.84, FACE + 0.2)
        finish(mark, f"legend_dpad_{name}", PRINT, keys[name])
    face_buttons(*FACE_BUTTONS, FACE, 0.98, 0.49, 0.2, KEY, 0.145, 0.03, mono=PRINT)


def build_nub():
    dish = [(0.2, -0.3), (0.2, 0.02), (0.5, 0.04), (0.57, 0.1), (0.57, 0.17), (0.52, 0.22), (0.4, 0.21), (0.02, 0.16)]
    nub = finish(lathe(dish, *NUB, FACE - 0.05, 48), "stick", RUBBER)
    dimples = [
        (NUB[0] + i * 0.1, NUB[1] + j * 0.1)
        for i in range(-4, 5) for j in range(-4, 5) if math.hypot(i, j) < 4.3
    ]
    finish(dots(dimples, 0.03, FACE + 0.15), "legend_stick", KEY, nub)


def build_strip():
    """The row of small buttons under the screen."""
    bowl = [(0.49 * math.cos(a), 0.13 + 0.52 * math.sin(a)) for a in (math.pi + math.pi * s / 16 for s in range(17))]
    for name, x in (("home", -4.78), ("select", 3.5), ("start", 4.6)):
        cap = key(shifted(bowl, x, STRIP_Y), FACE, 0.09, f"button_{name}", KEY, edge=0.04, triangles=700)
        print_text(name.upper(), f"legend_button_{name}", x, STRIP_Y - 0.03, FACE + 0.09, 0.19, PRINT, cap)
    for name, x in (("volume_down", -3.52), ("volume_up", -2.42), ("display", 1.75), ("sound", 2.49)):
        cap = round_button(name, x, STRIP_Y, FACE, 0.26, 0.09, KEY, edge=0.04)
        z = FACE + 0.09
        if name.startswith("volume"):
            bars = [stroke([(-0.08, 0), (0.08, 0)], 0.03, x, STRIP_Y, z, closed=False)]
            if name == "volume_up":
                bars.append(stroke([(0, -0.08), (0, 0.08)], 0.03, x, STRIP_Y, z, closed=False))
        elif name == "display":
            bars = [stroke([(0.1, 0.08), (-0.1, 0.08), (-0.1, -0.08), (0.1, -0.08)], 0.025, x, STRIP_Y, z)]
        else:
            bars = [
                stroke([(0.08, 0.05), (0, 0.12), (0, -0.09)], 0.025, x, STRIP_Y, z, closed=False),
                stroke(circle(0.03, 8), 0.04, x - 0.04, STRIP_Y - 0.09, z),
            ]
        finish(join(bars), f"legend_{name}", PRINT, cap)
    print_text("VOL", "label_volume", -2.97, STRIP_Y, FACE, 0.2, PRINT)


def build_fittings():
    slots = [slab(side * 5.53, -2.75, FACE, (0.42, 0.18, 0.02), 0.008) for side in (-1, 1)]
    lamps = [
        disc(x, y, FACE, 0.05, 0.02, 0.005, segments=16)
        for x, y in ((-7.87, -1.71), (-7.56, -2.45), (7.98, -1.72), (7.6, -2.45))
    ]
    finish(join(slots), "strap_slots", RECESS)
    finish(join(lamps), "lamps", LINE)
    print_text("POWER", "label_power", 7.35, -1.7, FACE, 0.26, GREEN)
    print_text("HOLD", "label_hold", 7.05, -2.45, FACE, 0.26, PRINT)
    finish(slab(6.5, -3.3, 0.3, (0.62, 0.3, 0.75), 0.08), "power_socket", YELLOW)
    finish(slab(8.23, -1.3, BAND_Z, (0.3, 1.1, 0.3), 0.1), "power_switch", SILVER)


def main():
    start_empty_scene()
    build_body()
    build_screen()
    build_pads()
    build_nub()
    build_strip()
    build_fittings()
    export(output_path(), root="pad")


main()
