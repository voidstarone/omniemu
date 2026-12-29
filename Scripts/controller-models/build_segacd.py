"""Builds the six-button Sega Genesis pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_segacd.py \
        -- Sources/OmniEmu/Resources/pad_segacd.usdz

Traced from photos of the US and European six-button pads after undoing their
perspective. Logos are left off. Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import circle, screw_holes  # noqa: E402
from partskit import button  # noqa: E402
from sdfkit import intersect, mesh_field, smoothstep, subtract  # noqa: E402
from segakit import (  # noqa: E402
    bounds_of, build_cable, build_halves, capsule, capsule_button, circle_region, flat_cap, inside,
    mirrored, write,
)
from tracekit import build_disc_pad, recenter, region  # noqa: E402

SHELL = ("shell", (0.022, 0.0225, 0.024), 0.55)
SHELL_BACK = ("shell_back", (0.018, 0.018, 0.02), 0.55)
GLOSS = ("gloss", (0.005, 0.005, 0.006), 0.12)
RUBBER = ("rubber", (0.03, 0.031, 0.033), 0.6)
CAP = ("cap", (0.014, 0.014, 0.015), 0.35)
GREY = ("cap_grey", (0.13, 0.13, 0.135), 0.4)
WHITE = ("legend_white", (0.85, 0.85, 0.85), 0.5)
MOULDED = ("legend_moulded", (0.24, 0.24, 0.25), 0.5)
ENGRAVED = ("legend_engraved", (0.015, 0.015, 0.016), 0.6)
HOLE = ("hole", (0.004, 0.004, 0.004), 0.8)

# The pad is about 14.6 cm wide. The straightened photo is still foreshortened
# from top to bottom, which the d-pad's round disc gives away.
PIXELS_PER_CM = 95.6
FORESHORTENING = 1.07
ORIGIN = (712, 420)


def px(x, y):
    return ((x - ORIGIN[0]) / PIXELS_PER_CM, (ORIGIN[1] - y) * FORESHORTENING / PIXELS_PER_CM)


def cm(pixels):
    return pixels / PIXELS_PER_CM


OUTLINE = mirrored([px(ORIGIN[0] + dx, y) for dx, y in (
    (0, 152), (110, 155), (210, 167), (310, 190), (416, 222), (520, 281), (614, 366), (672, 455),
    (697, 550), (700, 625), (686, 690), (650, 745), (590, 780), (515, 792), (440, 778), (375, 748),
    (300, 706), (200, 666), (100, 646), (0, 640),
)])
DPAD, DPAD_RADIUS = px(378, 402), cm(126)
DPAD_WELL, DPAD_WELL_RADIUS = px(378, 425), cm(221)
BUTTON_WELL = [
    (u * math.cos(-0.2) - v * math.sin(-0.2) + px(1052, 0)[0], u * math.sin(-0.2) + v * math.cos(-0.2) + px(0, 412)[1])
    for u, v in ((2.6 * math.cos(a), 2.25 * math.sin(a)) for a in np.linspace(0, 2 * np.pi, 72, endpoint=False))
]
BIG = {"a": px(962, 480), "b": px(1082, 412), "c": px(1208, 371)}
SMALL = {"x": px(906, 344), "y": px(1014, 302), "z": px(1122, 281)}
BIG_RADIUS, SMALL_RADIUS = cm(62), cm(43)
START = px(712, 341)
START_WELL = (cm(62), cm(25))
MODE_X = 1.95
SCREWS = [(-5.3, 1.0), (5.3, 1.0), (-5.6, -2.9), (5.6, -2.9), (0, 1.8)]


def front_height(x, y):
    lobes = np.clip((-y - 0.2) / 4, 0, 1) ** 2
    height = 1.2 - 0.0075 * x * x - 0.5 * lobes
    ring = np.hypot(x - DPAD_WELL[0], y - DPAD_WELL[1])
    height = height - 0.36 * (1 - smoothstep(1.35, DPAD_WELL_RADIUS, ring))
    return height - 0.2 * smoothstep(0, 1.0, -region(BUTTON_WELL, x, y))


def proud(x, y):
    """Rise of a button from 0.5 to a little over the surface around it."""
    return front_height(*np.reshape((x, y), (2, 1, 1, 1))).item() - 0.2


def back_height(x, y):
    """Shallow belly that swells under the palms."""
    palms = smoothstep(2.6, 5.4, np.abs(x)) * (1 - smoothstep(0.5, 2.8, y))
    return -1.0 - 0.5 * palms


def parting(x, y):
    return np.full(np.broadcast(x, y).shape, -0.45)


def top_plate(x, y, z):
    """Region of the band let into the top edge."""
    ends = np.abs(x) - 2.55 - 1.2 * (y - 2.5)
    return np.maximum(np.maximum(-region(OUTLINE, x, y) - 0.4, ends), 1.6 - y)


def mode_slot(x, y, z):
    """Region of the top edge the Mode button sits in."""
    return intersect(np.abs(x - MODE_X) - 0.55, np.abs(z + 0.02) - 0.2, 0.15)


def shell(x, y, z):
    outline = region(OUTLINE, x, y)
    solid = intersect(outline, z - front_height(x, y), 0.75)
    solid = intersect(solid, back_height(x, y) - z, 0.6)
    wells = np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.09
    for spots, radius in ((BIG, BIG_RADIUS), (SMALL, SMALL_RADIUS)):
        for bx, by in spots.values():
            wells = np.minimum(wells, np.hypot(x - bx, y - by) - radius - 0.05)
    wells = np.minimum(wells, capsule(x, y, *START, *START_WELL, 0))
    solid = subtract(solid, np.maximum(wells, 0.45 - z), 0.05)
    slot = np.maximum(mode_slot(x, y, z) - 0.04, np.maximum(-outline - 0.35, 1.5 - y))
    return subtract(solid, slot, 0.02)


def build_mode():
    def key(x, y, z):
        proud = region(OUTLINE, x, y) - 0.12
        return np.maximum(intersect(proud, mode_slot(x, y, z), 0.08), 2.0 - y)

    low, high = (MODE_X - 0.8, 1.9, -0.4), (MODE_X + 0.8, 3.4, 0.4)
    finish(recenter(mesh_field(key, low, high, 0.03, 1_800)), "button_mode", GREY)


def main():
    start_empty_scene()
    panels = {
        "panel_dpad": (
            circle_region(*DPAD_WELL, DPAD_WELL_RADIUS), GLOSS,
            bounds_of(circle(*DPAD_WELL, DPAD_WELL_RADIUS)),
        ),
        "panel_buttons": (inside(BUTTON_WELL), GLOSS, bounds_of(BUTTON_WELL)),
        "top_plate": (top_plate, SHELL_BACK, (-3.4, 1.4, 3.4, 3.2)),
    }
    body = build_halves(
        shell, parting, panels, SHELL, SHELL_BACK,
        (-7.6, -4.6, -1.8), (7.6, 3.4, 1.5), budget=(15_000, 4_500, 5_000),
    )
    build_disc_pad(*DPAD, 0.62, DPAD_RADIUS, cm(36), RUBBER, rise=0.62, relief=0.2)
    for letter, (x, y) in BIG.items():
        cap = flat_cap(f"button_{letter}", x, y, 0.5, BIG_RADIUS, proud(x, y), CAP)
        write(letter.upper(), x, y, 0.46, 0.34, MOULDED, cap, math.radians(20))
    for letter, (x, y) in SMALL.items():
        cap = finish(button(x, y, 0.5, SMALL_RADIUS, proud(x, y)), f"button_{letter}", GREY)
        write(letter.upper(), x, y, 0.36, 0.3, ENGRAVED, cap, math.radians(20))
    capsule_button("button_start", *START, 0.62, cm(53), cm(18), 0.62, 0, GREY)
    write("START", START[0], START[1] - 0.45, 0.92, 0.2, WHITE, body, name="print_start")
    build_mode()
    write("MODE", MODE_X, 2.62, 0.5, 0.13, MOULDED, bpy.data.objects["top_plate"], -0.13, name="print_mode")
    build_cable(0, px(0, 152)[1], 0, RUBBER)
    screw_holes(SCREWS, 0.26, HOLE, bpy.data.objects["body_back"])
    export(output_path(), root="pad")


main()
