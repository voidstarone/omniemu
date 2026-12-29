"""Builds the original Game Boy (DMG-01) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gb.py \
        -- Sources/OmniEmu/Resources/pad_gb.usdz

Positions are measured on rectified photos of the launch model; the
maker's wordmark is left off. Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    FUTURA, capsule, circle, cross_outline, decal, even_shading, label, pockets, prism, rounded_rect,
    slots, triangle,
)
from modelkit import disc, export, finish, join, output_path, slab, start_empty_scene  # noqa: E402
from partskit import build_cross  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, subtract  # noqa: E402

SHELL = ("shell", (0.56, 0.54, 0.49), 0.6)
MOULDED = ("moulded", (0.44, 0.425, 0.385), 0.6)
LENS = ("lens", (0.23, 0.225, 0.27), 0.25)
SCREEN = ("screen", (0.21, 0.29, 0.04), 0.3)
BLACK = ("black", (0.012, 0.012, 0.014), 0.35)
MAGENTA = ("magenta", (0.34, 0.012, 0.12), 0.3)
PILL = ("pill", (0.24, 0.235, 0.26), 0.7)
NAVY = ("navy", (0.035, 0.03, 0.27), 0.5)
STRIPE = ("stripe", (0.3, 0.02, 0.17), 0.5)
PRINT = ("print", (0.62, 0.62, 0.66), 0.5)

FRONT, BACK = 1.6, -1.6
WELL_FLOOR = FRONT - 0.3
OUTLINE = rounded_rect(0, 0, 9.0, 14.8, (0.4, 0.4, 0.4, 1.9), steps=16)
LENS_OUTLINE = rounded_rect(0, 3.12, 7.9, 5.94, (0.35, 0.35, 0.35, 1.4))
TOP_SEAM = 6.62
NOTCH = 4.0

DPAD, REACH, ARM = (-2.65, -2.9), 1.03, 0.36
FACE_BUTTONS = {"button_b": (1.8, -3.15), "button_a": (3.29, -2.47)}
LETTERS = {"button_b": ("B", 2.27, -4.03), "button_a": ("A", 3.73, -3.38)}
PILLS = {"button_select": (-1.21, -5.04), "button_start": (0.31, -5.04)}
PILL_LABELS = {"button_select": (-1.03, -5.45), "button_start": (0.49, -5.44)}
BUTTON_RADIUS = 0.53
SLANT = math.radians(26)
SPEAKER = [((1.16 + k * 0.44, -5.98 + k * 0.236), (1.84 + k * 0.44, -7.13 + k * 0.236)) for k in range(6)]

WELLS = [
    cross_outline(*DPAD, REACH, ARM),
    *(circle(x, y, BUTTON_RADIUS) for x, y in FACE_BUTTONS.values()),
    *(capsule(x, y, 1.02, 0.3, SLANT) for x, y in PILLS.values()),
]


def shell(x, y, z):
    outline = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]
    solid = intersect(intersect(outline, z - FRONT, 0.16), BACK - z, 0.45)
    solid = subtract(solid, pockets(x, y, z, WELLS, WELL_FLOOR), 0.03)
    solid = subtract(solid, slots(x, y, z, SPEAKER[:1], 0.15, FRONT - 0.07), 0.03)
    solid = subtract(solid, slots(x, y, z, SPEAKER[1:], 0.15, FRONT - 0.4), 0.03)
    # The groove under the top edge and the notches either side of it.
    notches = np.maximum(np.abs(np.abs(x) - NOTCH) - 0.045, TOP_SEAM - y)
    groove = np.minimum(np.abs(y - TOP_SEAM) - 0.05, notches)
    skin = np.minimum(FRONT - 0.1 - z, -0.08 - outline)
    solid = subtract(solid, np.maximum(np.maximum(groove, skin), -0.1 - z), 0.01)
    seam = np.maximum(np.abs(z + 0.1) - 0.035, -0.07 - outline)
    solid = subtract(solid, seam, 0.02)
    return subtract(solid, back_cuts(x, y, z, outline), 0.03)


def back_cuts(x, y, z, outline):
    """Cartridge slot, grip ridges and battery door."""
    slot = np.maximum(np.maximum(np.abs(x) - 3.0, 4.0 - y), z + 1.0)
    phase = np.abs((y + 0.7) % 0.42 - 0.21) - 0.09
    band = np.maximum(-5.3 - y, y + 0.7)
    rib_depth = np.maximum(-0.06 - outline, z + 0.3)
    across_back = np.maximum(z - BACK - 0.06, 0.25 - np.abs(np.abs(x) - 3.2))
    ridges = np.maximum(np.maximum(phase, band), np.minimum(rib_depth, across_back))
    door = np.abs(np.maximum(np.abs(x) - 3.0, np.abs(y + 3.7) - 3.0)) - 0.035
    door = np.maximum(door, z - BACK - 0.08)
    return np.minimum(np.minimum(slot, ridges), door)


def build_shell():
    low, high = (-4.8, -7.7, -1.9), (4.8, 7.7, 1.9)
    body = finish(mesh_field(shell, low, high, 0.05, 24_000), "body", SHELL)
    even_shading(body)
    for index, well in enumerate(WELLS):
        finish(prism(well, WELL_FLOOR - 0.05, WELL_FLOOR + 0.02), f"well_{index}", BLACK)
    backing = rounded_rect(2.6, -5.95, 3.2, 2.6, (0.3, 0.3, 0.3, 1.2))
    finish(prism(backing, FRONT - 0.45, FRONT - 0.35), "speaker", BLACK)
    return body


def build_screen():
    lens = finish(prism(LENS_OUTLINE, FRONT - 0.1, FRONT + 0.02, 0.02), "lens", LENS)
    decal(rounded_rect(0, 3.1, 4.94, 4.52, 0.03), lens, SCREEN)
    for x, width in ((-2.6, 2.07), (3.12, 0.89)):
        decal(rounded_rect(x, 5.78, width, 0.055, 0.01), lens, STRIPE)
        decal(rounded_rect(x, 5.63, width, 0.055, 0.01), lens, NAVY)
    label("DOT MATRIX WITH STEREO SOUND", 0.55, 5.7, 0.27, lens, PRINT, font=FUTURA, spacing=1.13)
    label("BATTERY", -3.22, 3.3, 0.255, lens, PRINT, font=FUTURA, spacing=1.1)
    decal(circle(-3.32, 3.78, 0.12), lens, BLACK)


def build_controls(body):
    build_cross(*DPAD, FRONT, REACH, ARM, BLACK, rise=0.3)
    for dx, dy in ((0, 1), (0, -1), (-1, 0), (1, 0)):
        x, y = DPAD[0] + dx * 1.23, DPAD[1] + dy * 1.23
        decal(triangle(x, y, 0.075, (dx, dy)), body, MOULDED)
    for name, (x, y) in FACE_BUTTONS.items():
        finish(prism(circle(x, y, BUTTON_RADIUS), WELL_FLOOR, FRONT + 0.3, 0.1, 5), name, MAGENTA)
        letter, lx, ly = LETTERS[name]
        label(letter, lx, ly, 0.38, body, NAVY, roll=SLANT)
    for name, (x, y) in PILLS.items():
        finish(prism(capsule(x, y, 1.02, 0.3, SLANT), WELL_FLOOR, FRONT + 0.12, 0.11), name, PILL)
        lx, ly = PILL_LABELS[name]
        label(name.removeprefix("button_").upper(), lx, ly, 0.31, body, NAVY, roll=SLANT, spacing=1.25)


def build_details(body):
    label("OFF • ON", -2.75, 7.02, 0.33, body, MOULDED)
    decal(triangle(-3.58, 7.02, 0.08, (-1, 0)), body, MOULDED)
    decal(triangle(-1.92, 7.02, 0.08, (1, 0)), body, MOULDED)
    label("PHONES", -0.45, -7.05, 0.26, body, MOULDED)
    finish(slab(-2.75, 7.42, -0.4, (0.9, 0.12, 0.4), 0.05), "power_switch", PILL)
    finish(disc(4.05, 2.0, 0.3, 0.55, 0.22, 0.02), "volume_wheel", BLACK)
    finish(slab(4.45, 4.35, 0.2, (0.12, 1.2, 0.55), 0.03), "link_port", MOULDED)
    screws = [disc(x, y, BACK + 0.02, 0.2, 0.06, 0.02) for x in (-3.75, 3.75) for y in (5.4, 0.4)]
    finish(join(screws), "screws", BLACK)


def main():
    start_empty_scene()
    body = build_shell()
    build_screen()
    build_controls(body)
    build_details(body)
    export(output_path(), root="pad")


main()
