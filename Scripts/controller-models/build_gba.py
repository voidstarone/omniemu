"""Builds the indigo Game Boy Advance and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gba.py \
        -- Sources/OmniEmu/Resources/pad_gba.usdz

The outline and control positions are traced from a rectified photo; the
maker's wordmarks are left off. Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    NARROW, aim, capsule, circle, cross_outline, decal, dpad_arrows, even_shading, label, pockets,
    printing, prism, rounded_rect, slots,
)
from modelkit import disc, export, finish, join, output_path, start_empty_scene  # noqa: E402
from partskit import build_cross, button  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract,
)

SHELL = ("shell", (0.085, 0.062, 0.33), 0.5)
MOULDED = ("moulded", (0.035, 0.025, 0.15), 0.55)
LENS = ("lens", (0.018, 0.02, 0.021), 0.2)
SCREEN = ("screen", (0.17, 0.175, 0.165), 0.3)
CONTROL = ("control", (0.62, 0.62, 0.65), 0.45)
ENGRAVED = ("engraved", (0.4, 0.4, 0.43), 0.5)
BLACK = ("black", (0.008, 0.008, 0.01), 0.6)

FRONT = 1.0
WELL_FLOOR = FRONT - 0.3


def mirrored(half):
    """Closed curve from its right half, listed top to bottom."""
    return smooth_curve(half + [(-x, y) for x, y in reversed(half) if x > 0])


OUTLINE = mirrored([
    (0, 3.92), (2.0, 3.92), (3.15, 3.9), (3.85, 3.74), (4.4, 3.44), (5.05, 3.13), (5.85, 2.96),
    (6.42, 2.86), (6.68, 2.62), (6.83, 1.95), (7.0, 0.7), (7.12, -0.8), (7.14, -1.8), (7.0, -2.5),
    (6.62, -3.08), (6.0, -3.4), (4.9, -3.68), (3.9, -3.95), (2.4, -4.12), (0, -4.18),
])
LENS_OUTLINE = mirrored([
    (0, 3.06), (1.8, 3.02), (2.95, 2.92), (3.4, 2.76), (3.58, 2.35), (3.68, 1.0), (3.78, -0.6),
    (3.84, -1.9), (3.76, -2.5), (3.4, -2.82), (2.1, -3.14), (0, -3.3),
])
SHOULDER = smooth_curve([
    (4.05, 3.45), (4.6, 3.6), (5.6, 3.52), (6.45, 3.32), (6.92, 2.95), (7.05, 2.4), (7.06, 2.12),
    (6.6, 2.0), (6.1, 2.3), (4.9, 2.6), (4.2, 3.0),
])
RAIL = smooth_curve([
    (6.98, 2.05), (7.1, 1.0), (7.22, -0.8), (7.25, -1.9), (7.12, -2.65), (6.7, -3.25), (6.1, -3.56),
    (5.85, -3.3), (6.3, -2.7), (6.6, -1.8), (6.5, 0.0), (6.4, 1.9),
])

DPAD, REACH, ARM = (-5.42, 0.5), 1.0, 0.37
FACE_BUTTONS = {"button_b": ("B", 4.58, 0.4), "button_a": ("A", 5.87, 0.88)}
BUTTON_RADIUS = 0.45
SMALL_BUTTONS = {"button_start": (-4.38, -1.5), "button_select": (-4.38, -2.33)}
SMALL_RADIUS = 0.25
SLANT = math.radians(-15)
SPEAKER = [((4.15, -1.24 - k * 0.3), (5.62, -0.84 - k * 0.3)) for k in range(5)]
SCREW_HOLES = ((-5.0, 2.45), (5.0, 2.45), (-6.45, -2.3), (6.45, -2.3))

WELLS = [
    cross_outline(*DPAD, REACH, ARM),
    *(circle(x, y, BUTTON_RADIUS) for _, x, y in FACE_BUTTONS.values()),
    *(circle(x, y, SMALL_RADIUS) for x, y in SMALL_BUTTONS.values()),
]


def tray(x, y):
    """Centre of the moulded pill that names a small button."""
    return x - 0.62 * math.cos(SLANT), y - 0.62 * math.sin(SLANT)


def back_height(x, y):
    """Battery and cartridge box in the middle, thinner wings that fill out
    again toward the palms."""
    box = 1 - smoothstep(3.15, 4.3 - 0.12 * y, np.abs(x))
    palm = smoothstep(4.4, 6.0, np.abs(x)) * smoothstep(1.5, -2.0, y)
    return -0.72 - 0.68 * box - 0.2 * palm


def outline_field(points, x, y):
    return polygon_distance(points, x[..., 0], y[..., 0])[..., None]


def shoulder(x, y, z):
    return intersect(outline_field(SHOULDER, np.abs(x), y), np.abs(z - 0.02) - 0.55, 0.28)


def rail(x, y, z):
    return intersect(outline_field(RAIL, np.abs(x), y), np.abs(z - 0.05) - 0.42, 0.2)


def shell(x, y, z):
    outline = outline_field(OUTLINE, x, y)
    # The sides tuck in below the face.
    solid = intersect(outline - 0.1 * np.minimum(z, 0), z - FRONT, 0.2)
    solid = intersect(solid, back_height(x, y) - z, 0.35)
    for part in (shoulder, rail):
        solid = subtract(solid, part(x, y, z) - 0.04, 0.03)
    solid = subtract(solid, pockets(x, y, z, WELLS, WELL_FLOOR), 0.03)
    solid = subtract(solid, slots(x, y, z, SPEAKER, 0.11, FRONT - 0.4), 0.02)
    trays = [capsule(*tray(*place), 1.3, 0.52, SLANT) for place in SMALL_BUTTONS.values()]
    solid = subtract(solid, pockets(x, y, z, trays, FRONT - 0.05, 0), 0.03)
    seam = np.maximum(np.abs(z + 0.1) - 0.035, -0.07 - outline)
    solid = subtract(solid, seam, 0.02)
    screws = np.minimum.reduce([np.hypot(x - sx, y - sy) for sx, sy in SCREW_HOLES]) - 0.24
    solid = subtract(solid, np.maximum(screws, z + 0.45), 0.03)
    door = np.abs(np.maximum(np.abs(x) - 3.1, np.abs(y + 1.95) - 1.95)) - 0.035
    label_plate = np.maximum(np.abs(x) - 2.35, np.abs(y - 3.0) - 0.65)
    cuts = np.minimum(np.maximum(door, z + 1.32), np.maximum(label_plate, z + 1.35))
    return subtract(solid, cuts, 0.02)


def build_shell():
    low, high = (-7.5, -4.5, -1.65), (7.5, 4.2, 1.2)
    body = finish(mesh_field(shell, low, high, 0.05, 24_000), "body", SHELL)
    even_shading(body)
    for index, well in enumerate(WELLS):
        finish(prism(well, WELL_FLOOR - 0.05, WELL_FLOOR + 0.02), f"well_{index}", BLACK)
    finish(prism(rounded_rect(4.9, -1.65, 1.9, 1.9, 0.1), FRONT - 0.45, FRONT - 0.35), "speaker", BLACK)
    return body


def build_edges():
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        ends = sorted((side * 3.9, side * 7.3))
        cap = mesh_field(shoulder, (ends[0], 1.8, -0.7), (ends[1], 3.8, 0.75), 0.05, 2_500)
        cap = finish(cap, f"shoulder_{suffix}", CONTROL)
        printing(letter, side * 5.6, 3.525, 0.0, 0.45, ENGRAVED, cap, normal=(side * 0.12, 0.99, 0))
        ends = sorted((side * 5.6, side * 7.5))
        strip = mesh_field(rail, (ends[0], -3.8, -0.6), (ends[1], 2.3, 0.7), 0.05, 1_500)
        finish(strip, f"rail_{suffix}", CONTROL)


def build_screen():
    lens = finish(prism(LENS_OUTLINE, FRONT - 0.1, FRONT + 0.02, 0.02), "lens", LENS)
    decal(rounded_rect(0, 0.2, 6.12, 4.08, 0.03), lens, SCREEN)


def build_controls(body):
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.26)
    dpad_arrows(*DPAD, 0.66, 0.16, ENGRAVED)
    for name, (letter, x, y) in FACE_BUTTONS.items():
        cap = finish(prism(circle(x, y, BUTTON_RADIUS), WELL_FLOOR, FRONT + 0.24, 0.1, 4), name, CONTROL)
        label(letter, x, y, 0.62, cap, ENGRAVED, font=NARROW)
    for name, (x, y) in SMALL_BUTTONS.items():
        finish(button(x, y, FRONT, SMALL_RADIUS, 0.2), name, CONTROL)
        lx, ly = tray(x, y)
        label(name.removeprefix("button_").upper(), lx - 0.14, ly + 0.03, 0.26, body, MOULDED, roll=SLANT)


def build_details(body):
    decal(circle(4.6, 2.5, 0.12), body, BLACK)
    label("POWER", 5.35, 2.5, 0.28, body, MOULDED)
    jack = disc(4.5, -3.8, 0.1, 0.3, 0.12, 0.02)
    finish(aim(jack, (4.5, -3.8, 0.1), (0.25, -0.97, 0)), "headphone_jack", BLACK)
    screws = [disc(x, y, -0.5, 0.2, 0.1, 0.02) for x, y in SCREW_HOLES]
    finish(join(screws), "screws", BLACK)


def main():
    start_empty_scene()
    body = build_shell()
    build_edges()
    build_screen()
    build_controls(body)
    build_details(body)
    export(output_path(), root="pad")


main()
