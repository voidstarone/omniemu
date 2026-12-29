"""Builds the black Sega Saturn pad (the Japanese shape) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_saturn.py \
        -- Sources/OmniEmu/Resources/pad_saturn.usdz

Traced from a near straight-on photo of the pad, with heights judged from
three-quarter photos. Logos are left off. Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import lettering, screw_holes, stamp  # noqa: E402
from partskit import button  # noqa: E402
from sdfkit import intersect, mesh_field, smooth_curve, smoothstep, subtract  # noqa: E402
from segakit import (  # noqa: E402
    FONTS, SANS, build_cable, build_halves, flat_cap, inside, mirrored, write,
)
from tracekit import Trace, build_disc_pad, recenter, region  # noqa: E402

SHELL = ("shell", (0.02, 0.02, 0.022), 0.65)
GLOSS = ("gloss", (0.006, 0.006, 0.007), 0.12)
RUBBER = ("rubber", (0.03, 0.031, 0.033), 0.6)
CAP = ("cap", (0.018, 0.018, 0.019), 0.35)
SHOULDER = ("shoulder_grey", (0.3, 0.31, 0.33), 0.35)
MOULDED = ("legend_moulded", (0.3, 0.3, 0.31), 0.5)
HOLE = ("hole", (0.004, 0.004, 0.004), 0.8)
# Lettering on the top edge reads with its head toward the player.
BACK_UP = (0, 0, 1)
SERIF = f"{FONTS}/Rockwell.ttc"

# The pad is about 14.3 cm wide and spans 1105 pixels.
px = Trace((636, 440), 77.3)

OUTLINE = mirrored(px.outline([(636 + dx, y) for dx, y in (
    (0, 190), (60, 188), (130, 178), (200, 165), (260, 163), (320, 177), (370, 206), (420, 255),
    (462, 322), (497, 402), (527, 490), (546, 570), (552, 640), (537, 700), (495, 748), (440, 770),
    (395, 772), (345, 757), (290, 722), (230, 680), (160, 640), (80, 613), (0, 606),
)]))
# The gloss plate runs off the lower edge between the two handles.
FACE_PLATE = smooth_curve(px.outline([
    (370, 708), (300, 685), (214, 610), (162, 520), (150, 440), (178, 370), (242, 300), (335, 243),
    (480, 212), (640, 207), (800, 213), (930, 241), (1024, 298), (1092, 372), (1122, 445), (1110, 520),
    (1062, 610), (972, 685), (902, 708), (800, 740), (636, 760), (472, 740),
]))
DPAD, DPAD_RADIUS, DISH_RADIUS = px(343, 447), px.length(108), px.length(160)
BIG = {"a": px(845, 540), "b": px(950, 468), "c": px(1063, 425)}
SMALL = {"x": px(803, 414), "y": px(886, 355), "z": px(983, 318)}
BIG_RADIUS, SMALL_RADIUS = px.length(49), px.length(38)
ROW_TURN = math.radians(28)
START, START_HALF = px(636, 535), (px.length(48), px.length(21))
TAB = px.outline([(523, 330), (545, 256), (556, 250), (718, 250), (729, 256), (751, 330)])
SHOULDER_SPAN = (2.55, 6.4)
SCREWS = [(-5.6, 0.5), (5.6, 0.5), (-5.7, -3.2), (5.7, -3.2), (0, 2.0)]


def front_height(x, y):
    lobes = np.clip((-y - 0.3) / 4, 0, 1) ** 2
    height = 1.2 - 0.008 * x * x - 0.5 * lobes - 0.05 * np.maximum(y - 1.8, 0) ** 2
    ring = np.hypot(x - DPAD[0], y - DPAD[1])
    return height - 0.32 * (1 - smoothstep(1.4, DISH_RADIUS, ring))


def proud(x, y):
    """Rise of a button from 0.45 to a little over the surface around it."""
    return front_height(*np.reshape((x, y), (2, 1, 1, 1))).item() - 0.13


def back_height(x, y):
    palms = smoothstep(2.4, 5.2, np.abs(x)) * (1 - smoothstep(-0.5, 2.0, y))
    return -1.15 - 0.55 * palms


def parting(x, y):
    return np.full(np.broadcast(x, y).shape, -0.4)


def oval(x, y, half_x, half_y):
    """Pointed oval around the start button: where two circles overlap."""
    radius = (half_x**2 + half_y**2) / (2 * half_y)
    return np.hypot(x - START[0], np.abs(y - START[1]) + radius - half_y) - radius


def body_solid(x, y, z):
    outline = region(OUTLINE, x, y)
    solid = intersect(outline, z - front_height(x, y), 0.65)
    return intersect(solid, back_height(x, y) - z, 0.75)


def shoulder_region(x, y, z):
    """Upper corners of the back half, where L and R wrap the edge."""
    across = np.abs(x)
    span = np.maximum(SHOULDER_SPAN[0] - across, across - SHOULDER_SPAN[1])
    sides = np.maximum(span, 0.55 - y + 0.1 * across)
    depth = np.maximum(z + 0.12, -1.05 - z)
    return np.maximum(intersect(sides, depth, 0.12), -region(OUTLINE, x, y) - 0.7)


def shell(x, y, z):
    solid = body_solid(x, y, z)
    wells = np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.09
    for spots, radius in ((BIG, BIG_RADIUS), (SMALL, SMALL_RADIUS)):
        for bx, by in spots.values():
            wells = np.minimum(wells, np.hypot(x - bx, y - by) - radius - 0.06)
    wells = np.minimum(wells, oval(x, y, START_HALF[0] + 0.12, START_HALF[1] + 0.08))
    solid = subtract(solid, np.maximum(wells, 0.4 - z), 0.06)
    groove = np.maximum(np.abs(region(TAB, x, y)) - 0.02, front_height(x, y) - 0.05 - z)
    solid = subtract(solid, np.maximum(groove, px(0, 326)[1] - y))
    return subtract(solid, shoulder_region(x, y, z) - 0.04, 0.02)


def build_shoulders():
    for side, suffix in ((-1, "left"), (1, "right")):
        def key(x, y, z):
            proud = body_solid(x, y, z) - 0.1
            return np.maximum(intersect(proud, shoulder_region(x, y, z), 0.1), -side * x)

        low = (min(side * 2.3, side * 6.8), 0.6, -1.3)
        high = (max(side * 2.3, side * 6.8), 4.0, 0.1)
        part = finish(recenter(mesh_field(key, low, high, 0.045, 3_000)), f"shoulder_{suffix}", SHOULDER)
        # Printed on the face that looks up and outward.
        x, y = 4.55 * side, 2.55
        sheet = lettering("L" if side < 0 else "R", 0.36, 0.42, font=SANS)
        stamp(sheet, f"legend_shoulder_{suffix}", MOULDED, part, (x, y, -0.6), (-1, 0.62 * side, 0), BACK_UP)


def main():
    start_empty_scene()
    panels = {"face_plate": (inside(FACE_PLATE), GLOSS, (-6.7, -4.0, 6.7, 3.2))}
    build_halves(
        shell, parting, panels, SHELL, SHELL,
        (-7.5, -4.6, -2), (7.5, 3.9, 1.5), budget=(12_500, 4_500, 12_000),
    )
    plate = bpy.data.objects["face_plate"]
    build_disc_pad(*DPAD, 0.58, DPAD_RADIUS, px.length(33), RUBBER, rise=0.62, relief=0.17)
    for letter, (x, y) in BIG.items():
        cap = flat_cap(f"button_{letter}", x, y, 0.45, BIG_RADIUS, proud(x, y), CAP, hollow=0.07)
        write(letter.upper(), x, y, 0.5, 0.38, MOULDED, cap, ROW_TURN, SERIF)
    for letter, (x, y) in SMALL.items():
        cap = finish(button(x, y, 0.45, SMALL_RADIUS, proud(x, y)), f"button_{letter}", CAP)
        write(letter.upper(), x, y, 0.38, 0.3, MOULDED, cap, ROW_TURN, SERIF)
    low, high = (START[0] - 0.8, START[1] - 0.5, 0.3), (START[0] + 0.8, START[1] + 0.5, 1.5)
    start = mesh_field(lambda x, y, z: np.maximum(
        intersect(oval(x, y, *START_HALF), z - 1.2, 0.06), 0.4 - z), low, high, 0.03, 1_800)
    finish(recenter(start), "button_start", RUBBER)
    write("START", *px(636, 474), 1.15, 0.2, MOULDED, plate, name="print_start")
    build_shoulders()
    build_cable(0, px(0, 192)[1], -0.1, RUBBER)
    screw_holes(SCREWS, 0.26, HOLE, bpy.data.objects["body_back"])
    export(output_path(), root="pad")


main()
