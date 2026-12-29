"""Builds the Atari 5200 CX52 controller and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_a5200.py \
        -- Sources/OmniEmu/Resources/pad_a5200.usdz

The key, band and corner positions were solved from four photos taken at
different angles, using the controller's mirror symmetry, and scaled to its
6.2 cm width. Object names are the contract with the app. Units are
centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import (  # noqa: E402
    ALUMINUM, BLACK, GLOSS_BLACK, ROUNDED_FONT, RUBBER, SCREW, box, cable_stub, line, loft,
    mesh_sloped, printed, rainbow, rounded_rect,
)
from modelkit import disc, export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402

RED = ("fire_red", (0.72, 0.03, 0.015), 0.45)
KEY = ("key", (0.03, 0.03, 0.032), 0.7)
YELLOW = ("legend_yellow", (0.95, 0.72, 0.02), 0.5)
GREEN = ("legend_green", (0.04, 0.4, 0.17), 0.5)
LEGEND_RED = ("legend_red", (0.65, 0.03, 0.03), 0.5)

HALF, TOP, BOTTOM = 3.1, 8.17, -8.2
FACE = 1.2
CHAMFER = 0.4
SEAM = 0.05
# The keypad half of the face slopes away from the silver band.
BAND = (-0.3, 0.6)
SLOPE = 0.145
TILT = math.atan(SLOPE)

KEY_COLUMNS = (-1.46, 0.0, 1.46)
KEY_ROWS = (-2.02, -3.42, -4.81, -6.21)
KEYS = (("1", "2", "3"), ("4", "5", "6"), ("7", "8", "9"), ("*", "0", "#"))
KEY_IDS = {"*": "star", "#": "hash"}
PANEL_DEPTH = 0.13
PANEL = (2.38, -7.45, -0.75)

FUNCTIONS = (("start", "START", -1.7, GREEN), ("pause", "PAUSE", 0.0, YELLOW), ("reset", "RESET", 1.7, LEGEND_RED))
FUNCTION_Y = 6.98
CONSOLE_FACE = 1.6
STICK_Y = 3.75
FIRE_Y = (5.72, 7.36)


def face_height(y):
    return FACE - SLOPE * np.maximum(BAND[0] - y, 0)


def seam_height(y):
    return line(y, (BOTTOM, -0.57), (TOP, -0.2))


def back_height(y):
    return line(y, (BOTTOM, -1.0), (TOP, -1.65))


def body(x, y, z):
    outline = rounded_rect(x, y - (TOP + BOTTOM) / 2, HALF, (TOP - BOTTOM) / 2, 0.12)
    face = z - face_height(y)
    solid = np.maximum(outline, face * 0.99)
    # Long glossy chamfers either side, a steeper one at each end.
    solid = np.maximum(solid, (np.abs(x) - HALF + face + CHAMFER) * 0.7071)
    solid = np.maximum(solid, (BOTTOM - y + 1.6 * face + 0.75) * 0.53)
    solid = np.maximum(solid, (y - TOP + face + 0.45) * 0.7071)
    console = np.maximum(np.abs(x) + (z - CONSOLE_FACE) * 0.4 - 2.6, z - CONSOLE_FACE)
    console = np.maximum(console, (6.16 - y + (z - CONSOLE_FACE) * 0.8) * 0.78)
    console = np.maximum(console, (y - 7.72 + (z - CONSOLE_FACE) * 0.8) * 0.78)
    solid = np.minimum(solid, np.maximum(np.maximum(console, outline), 0.5 - z))
    return intersect(solid, back_height(y) - z, 0.18)


def recesses(x, y, z):
    """Everything sunk into the face: keypad panel, wells, latch notch."""
    height = z - face_height(y)
    half_x, low, high = PANEL
    cut = np.maximum(rounded_rect(x, y - (low + high) / 2, half_x, (high - low) / 2, 0.05), -height - PANEL_DEPTH)
    notch = rounded_rect(x, y + 8.0, 1.0, 1.0, 0.12)
    cut = np.minimum(cut, np.maximum(notch, -height - 0.24))
    for column in KEY_COLUMNS:
        for row in KEY_ROWS:
            # Funnel shaped, so each well shows a bevelled rim.
            flare = np.clip(height + PANEL_DEPTH, -0.3, 0) * 0.35
            well = rounded_rect(x - column, y - row - 0.02, 0.62 + flare, 0.54 + flare, 0.04)
            cut = np.minimum(cut, np.maximum(well, -height - 0.45))
    for _, _, column, _ in FUNCTIONS:
        well = rounded_rect(x - column, y - FUNCTION_Y, 0.75, 0.56, 0.04)
        cut = np.minimum(cut, np.maximum(well, 1.15 - z))
    fire = rounded_rect(y - sum(FIRE_Y) / 2, z + 0.15, 0.9, 0.98, 0.05)
    return np.minimum(cut, np.maximum(fire, HALF - 0.25 - np.abs(x)))


def band_region(x, y, z):
    return np.maximum(np.maximum(y - BAND[1], BAND[0] - y), 0.72 - z)


def shell(x, y, z):
    solid = subtract(body(x, y, z), recesses(x, y, z), 0.015)
    return np.maximum(solid, -(band_region(x, y, z) - 0.015))


def build_shell():
    low, high = (-3.25, -8.35, -1.8), (3.25, 8.3, 1.75)
    middle = sum(BAND) / 2

    def face(x, y, z):
        return intersect(shell(x, y, z), seam_height(y) + SEAM / 2 - z, 0.03)

    def upper(x, y, z):
        return np.maximum(face(x, y, z), middle - y)

    def keypad(x, y, z):
        return np.maximum(face(x, y, z), y - middle)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - seam_height(y) + SEAM / 2, 0.03)

    def band(x, y, z):
        return np.maximum(body(x, y, z) - 0.03, band_region(x, y, z))

    finish(mesh_field(upper, (-3.25, 0, -0.6), high, 0.05, 11_000), "body", GLOSS_BLACK)
    frame = mesh_sloped(
        keypad, BAND[0], FACE, SLOPE, (-3.25, -8.3, -1.9), (3.25, 0.75, 0.15), 0.04, 15_000
    )
    finish(frame, "keypad_frame", GLOSS_BLACK)
    finish(mesh_field(back, low, high, 0.07, 5_000), "body_back", BLACK)
    finish(mesh_field(band, (-3.25, -0.5, 0.6), (3.25, 0.8, 1.3), 0.03, 1_500), "silver_band", ALUMINUM)
    # The textured area the stick stands in.
    finish(box(0, 3.4, FACE, (5.3, 5.45, 0.03), 0.008), "face_texture", BLACK)


def build_keypad():
    # Slots that hold the top of a game's keypad overlay.
    for x in (-0.95, 0.95):
        y = PANEL[2] - 0.12
        slot = box(x, y, float(face_height(y)) - PANEL_DEPTH, (0.75, 0.09, 0.02), 0.004, TILT)
        finish(slot, "overlay_slot", SCREW)
    for row, labels in zip(KEY_ROWS, KEYS):
        surface = float(face_height(row)) + 0.03
        for column, label in zip(KEY_COLUMNS, labels):
            name = f"button_{KEY_IDS.get(label, label)}"
            size = (0.94, 0.78, 0.5)
            key = finish(box(column, row, surface - 0.25, size, 0.06, TILT, segments=3), name, KEY)
            printed(label, column, row, surface, 0.66 if label != "*" else 1.0, f"legend_{name}", YELLOW, key,
                    tilt=TILT)


def build_console_buttons():
    for name, label, x, spec in FUNCTIONS:
        cap = box(x, FUNCTION_Y, CONSOLE_FACE - 0.3, (1.3, 0.95, 0.5), 0.04)
        cap = finish(cap, f"button_{name}", KEY)
        printed(label, x, FUNCTION_Y, CONSOLE_FACE - 0.05, 0.36, f"legend_button_{name}", spec, cap,
                font=ROUNDED_FONT)


def build_fire_buttons():
    y, length = sum(FIRE_Y) / 2, FIRE_Y[1] - FIRE_Y[0]
    for side, suffix in ((-1, "left"), (1, "right")):
        for level, z in (("upper", 0.34), ("lower", -0.62)):
            cap = box(side * (HALF - 0.02), y, z, (0.62, length, 0.9), 0.07, segments=3)
            finish(cap, f"button_fire_{level}_{suffix}", RED)


def fluted(radius, groove):
    """Circle with eighteen narrow grooves cut to `groove` deep."""
    flutes, steps = 18, 8
    points = []
    for step in range(flutes * steps):
        turn = 2 * math.pi * step / (flutes * steps)
        r = radius - (groove if step % steps == 0 else 0)
        points.append((r * math.cos(turn), r * math.sin(turn)))
    return points


def build_stick():
    bezel = [
        (2.43, -0.1), (2.43, 0.05), (2.04, 0.36), (1.98, 0.37), (1.94, 0.33), (1.92, 0.03), (0.02, 0.03),
    ]
    finish(lathe(bezel, 0, STICK_Y, FACE, 72), "stick_bezel", GLOSS_BLACK)
    boot = [(1.78, 0.0)]
    for radius, base in ((1.6, 0.22), (1.3, 0.42)):
        boot += [(radius + 0.18 * math.cos(a), base + 0.18 * math.sin(a)) for a in np.radians((-10, 30, 65, 95, 130))]
        boot += [(radius - 0.17, base + 0.02)]
    boot += [(1.0, 0.5), (0.02, 0.5)]
    finish(lathe(boot, 0, STICK_Y, FACE, 56), "boot", RUBBER)

    knob = [
        (fluted(1.1, 0), 0.5), (fluted(1.22, 0.0), 0.56), (fluted(1.24, 0.0), 0.68), (fluted(1.235, 0.09), 0.74),
        (fluted(1.02, 0.09), 3.6), (fluted(1.01, 0.0), 3.66), (fluted(0.99, 0), 3.86), (fluted(0.76, 0), 4.14),
        (fluted(0.7, 0), 4.14), (fluted(0.66, 0), 4.05),
    ]
    stick = finish(loft(knob, 0, STICK_Y, FACE), "stick", GLOSS_BLACK)
    rings = [(0.66, -0.02), (0.66, 0.0)]
    for radius in (0.56, 0.45, 0.34, 0.23, 0.12):
        rings += [(radius + 0.03, 0.0), (radius, 0.045), (radius - 0.035, 0.0)]
    finish(lathe(rings + [(0.02, 0.0)], 0, STICK_Y, FACE + 4.05, 36), "legend_stick", RUBBER, stick)


def build_back():
    for x in (-2.4, 2.4):
        for y in (-7.0, 6.9):
            finish(disc(x, y, float(back_height(y)), 0.24, 0.05, 0.01, segments=20), "screw_hole", SCREW)


def main():
    start_empty_scene()
    build_shell()
    build_keypad()
    build_console_buttons()
    build_fire_buttons()
    build_stick()
    build_back()
    rainbow("stripe", (-1.1, -0.06), (2.0, -0.06), 0.1, lambda y: FACE + 0.03)
    cable_stub(1.45, TOP - 0.15, 0.0, 0.45, 1.5)
    export(output_path(), root="pad")


main()
