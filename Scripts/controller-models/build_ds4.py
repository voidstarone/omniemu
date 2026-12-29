"""Builds the original black DualShock 4 as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_ds4.py \
        -- Sources/OmniEmu/Resources/pad_ds4.usdz

The outline and controls are traced from a scale drawing of the front, the
depth from a camera fitted to a photo. Logos are left off, so the PS button
is lettered PS.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, slab, start_empty_scene  # noqa: E402
from partskit import surface_z  # noqa: E402
from playstationkit import (  # noqa: E402
    build_pair, concave_stick, direction_key, direction_keys, filled, flat_distance, lever_field, mirrored,
    pillow, print_on, rounded, rounded_box, speaker_holes,
)
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract  # noqa: E402
from sonykit import DIRECTIONS, arrow, face_buttons, flatten_shading, key, print_text, round_button, smooth_union  # noqa: E402

SHELL = ("shell", (0.017, 0.017, 0.018), 0.48)
SHELL_BACK = ("shell_back", (0.014, 0.014, 0.015), 0.65)
TOUCHPAD = ("touchpad", (0.011, 0.011, 0.012), 0.4)
KEY = ("key", (0.013, 0.013, 0.014), 0.22)
BUTTON = ("button", (0.012, 0.012, 0.013), 0.25)
SHOULDER = ("shoulder", (0.02, 0.02, 0.021), 0.35)
RUBBER = ("rubber", (0.032, 0.032, 0.034), 0.8)
BALL = ("ball", (0.01, 0.01, 0.011), 0.3)
RECESS = ("recess", (0.002, 0.002, 0.002), 0.7)
PRINT = ("print", (0.3, 0.3, 0.31), 0.5)
FAINT = ("faint_print", (0.045, 0.045, 0.048), 0.5)
WHITE = ("legend_white", (0.8, 0.8, 0.8), 0.4)
LIGHT = ("light_bar", (0.03, 0.2, 0.85), 0.3)

DISC_X, DISC_Y, DISC_RADIUS = 5.03, 2.2, 1.88
DISC_TOP = 1.2
FACE = 1.0
STICK_X, STICK_Y = 2.6, 0.0
COLLAR_RADIUS, WELL_RADIUS, COLLAR_TOP = 1.45, 1.06, 1.2
SEAM = 0.045

FRONT_HALF = [
    (2.4, 4.51), (3.45, 4.52), (3.95, 4.68), (4.87, 4.79), (5.6, 4.7), (6.05, 4.52), (6.35, 4.1), (6.72, 3.54),
    (6.97, 2.93), (7.21, 2.09), (7.44, 1.2), (7.68, 0.03), (7.87, -1.15), (8.02, -2.33), (8.1, -3.21), (8.0, -3.8),
    (7.66, -4.39), (7.2, -4.78), (6.3, -5.03), (5.5, -4.83), (4.93, -4.39), (4.61, -3.8), (4.3, -2.92),
    (3.99, -2.03), (3.75, -1.6), (3.3, -1.4), (2.4, -1.36),
]
FRONT_OUTLINE = mirrored(4.51, FRONT_HALF, -1.36)
# Behind, the top edge between the triggers and the bottom edge between the
# grips both lean in.
BACK_OUTLINE = mirrored(
    4.05,
    [(x, y - 0.42 * (1 - smoothstep(3.4, 5.0, x))) if y > 4 else (x, y) for x, y in FRONT_HALF[:-4]]
    + [(3.95, -1.7), (3.65, -1.25), (3.2, -1.02), (2.4, -0.97)], -0.97,
)
TOUCHPAD_OUTLINE = rounded_box(2.68, 2.5, 0.38, 0, 4.12)
SHARE_X, SHARE_Y = 3.3, 3.77

BUMPER_OUTLINE = smooth_curve([
    (3.93, 3.9), (3.93, 4.4), (3.95, 4.82), (4.4, 4.97), (4.95, 5.03), (5.45, 4.95), (5.88, 4.76), (5.93, 4.4), (5.93, 3.9),
])
# Trigger seen from the side as (z, y): nearly level on top, with a lip that
# hangs behind the pad.
TRIGGER_PROFILE = smooth_curve([
    (-0.86, 4.0), (-0.86, 4.72), (-1.05, 4.92), (-1.5, 4.9), (-2.1, 4.74), (-2.7, 4.6), (-3.2, 4.56), (-3.36, 4.42),
    (-3.2, 4.24), (-2.75, 3.95), (-2.3, 3.5), (-1.9, 3.1), (-1.3, 3.1),
])
LIGHT_BAR = [(1.9, -0.28), (-1.9, -0.28), (-1.95, -0.45), (-1.6, -0.62), (-0.5, -0.92), (0.5, -0.92), (1.6, -0.62), (1.95, -0.45)]


def grip_drop(y):
    """0 on the face, growing to 1 at the tips of the grips."""
    return np.clip((1.4 - y) / 6.4, 0, 1) ** 1.35


def grip_weight(x, y):
    """1 in the grips and 0 in the middle of the pad."""
    return smoothstep(2.3, 5.0, np.abs(x) + 0.12 * y)


def front_surface(x, y):
    height = FACE - 2.6 * grip_drop(y) * grip_weight(x, y)
    radius = 0.75 + 0.75 * grip_weight(x, y) * smoothstep(3.6, 0.5, y) - 0.25 * smoothstep(3.4, 4.2, y)
    return height, radius


def back_surface(x, y):
    grip = grip_weight(x, y)
    height = -1.45 - grip * (0.1 + 2.25 * smoothstep(3.4, -4.2, y))
    return height, 0.7 + 0.85 * grip


def discs(x, y, z):
    """The flat round facets under the direction keys and face buttons."""
    ring = np.hypot(np.abs(x) - DISC_X, y - DISC_Y) - DISC_RADIUS - 0.12 * np.clip(DISC_TOP - z, 0, 2)
    return intersect(intersect(ring, z - DISC_TOP, 0.05), -0.2 - z)


def collars(x, y, z):
    """Stick turrets that flare and reach below the bottom edge."""
    depth = np.clip(COLLAR_TOP - z, 0, 3)
    flare = 0.17 * smoothstep(0, 0.9, depth)
    ring = np.hypot(np.abs(x) - STICK_X, y - STICK_Y + 1.1 * flare) - COLLAR_RADIUS - flare
    return intersect(intersect(ring, z - COLLAR_TOP, 0.16), -0.9 - z, 0.6)


def bumper_region(x, y, z):
    sides = flat_distance(BUMPER_OUTLINE, np.abs(x), y)
    return rounded(rounded(sides, z - 0.6, 0.25), -0.76 - z, 0.06)


def trigger_reach(y, z):
    narrow = 0.35 * smoothstep(-1.2, -3.4, z) + 0.2 * smoothstep(4.2, 3.1, y)
    return 1.0 - narrow, 1.0 - narrow


trigger = lever_field(TRIGGER_PROFILE, 4.93, trigger_reach, 0.36)


def touchpad_region(x, y, z):
    return intersect(flat_distance(TOUCHPAD_OUTLINE, x, y), 0.05 - z, 0.1)


def light_region(x, y, z):
    return np.maximum(polygon_distance(np.array(LIGHT_BAR), x, z), 3 - y)


def body(x, y, z):
    solid = pillow(
        FRONT_OUTLINE, BACK_OUTLINE, front_surface(x, y), back_surface(x, y), x, y, z, (0.3, -1.4),
    )
    solid = smooth_union(solid, discs(x, y, z), 0.2)
    return smooth_union(solid, collars(x, y, z), 0.16)


def shell(x, y, z):
    solid = body(x, y, z)
    well = np.hypot(np.abs(x) - STICK_X, y - STICK_Y) - WELL_RADIUS
    solid = subtract(solid, np.maximum(well, 0.3 - z), 0.09)
    solid = subtract(solid, touchpad_region(x, y, z) - SEAM, 0.03)
    solid = subtract(solid, bumper_region(x, y, z) - 0.05, 0.03)
    return subtract(solid, trigger(x, y, z) - 0.07, 0.04)


def front_region(x, y, z):
    """The front plate: above the side seam and above the textured ends of
    the grips, whose edge sweeps across them."""
    parting = -0.45 - 2.35 * grip_drop(y) * grip_weight(x, y)
    across = np.clip((np.abs(x) - 4.4) / 3.7, 0, 1)
    sweep = -3.55 - 0.75 * across * (1 - across) * 2.2 + 0.95 * across**3
    return rounded(parting - z, sweep - y, 0.45)


def build_shell():
    low, high = (-8.4, -5.3, -4.3), (8.4, 5.1, 1.5)

    def front(x, y, z):
        return intersect(shell(x, y, z), front_region(x, y, z) + SEAM / 2, 0.09)

    def back(x, y, z):
        solid = subtract(shell(x, y, z), light_region(x, y, z) - 0.03, 0.02)
        return intersect(solid, -front_region(x, y, z) + SEAM / 2, 0.09)

    plate = finish(mesh_field(front, low, high, 0.055, 20_000), "body", SHELL)
    rear = finish(mesh_field(back, low, high, 0.07, 11_000), "body_back", SHELL_BACK)
    for half in (plate, rear):
        flatten_shading(half)
    return plate


def build_edge():
    """Touchpad, light bar, L1, R1, L2 and R2."""
    def pad(x, y, z):
        return intersect(body(x, y, z), touchpad_region(x, y, z), 0.05)

    def light(x, y, z):
        return intersect(body(x, y, z), np.maximum(light_region(x, y, z), 3.6 - y), 0.03)

    finish(mesh_field(pad, (-2.9, 1.4, 0), (2.9, 4.8, 1.3), 0.05, 2_600), "touchpad", TOUCHPAD)
    finish(mesh_field(light, (-2.1, 3.5, -1.1), (2.1, 4.8, 0), 0.05, 1_200), "light_bar", LIGHT)
    bumpers = build_pair(bumper_region, "shoulder", (3.7, 3.7, -0.9), (6.1, 5.2, 0.6), SHOULDER, 0.045, 1_800)
    triggers = build_pair(trigger, "trigger", (3.7, 2.9, -3.6), (6.1, 5.1, -0.7), SHOULDER, 0.05, 1_800)
    for suffix, letter, side in (("left", "L", -1), ("right", "R", 1)):
        for parts, digit, z in ((bumpers, "1", -0.2), (triggers, "2", -1.75)):
            part = parts[suffix]
            print_on(
                part, letter + digit, f"legend_{part.name}", (side * 4.93, 8, z), (0, -1, 0), (0, 0, -1), 0.4, PRINT, True,
            )


def build_controls(plate):
    direction_keys(direction_key(1.32, 0.24, 0.445, 0.6), -DISC_X, DISC_Y, DISC_TOP, 0.32, KEY)
    for dx, dy in DIRECTIONS.values():
        mark = filled(arrow(0.17, (dx, dy)), -DISC_X + dx * 1.56, DISC_Y + dy * 1.56, DISC_TOP, 0.008)
        finish(mark, "direction_mark", FAINT)
    face_buttons(DISC_X + 0.03, DISC_Y, DISC_TOP, 1.19, 0.5, 0.28, BUTTON, 0.285, 0.05)
    for name, side, text in (("button_select", -1, "SHARE"), ("button_start", 1, "OPTIONS")):
        x = side * SHARE_X
        key(rounded_box(0.25, 0.44, 0.24, x, SHARE_Y), surface_z([plate], x, SHARE_Y), 0.13, name, BUTTON, edge=0.06, triangles=600)
        print_on(plate, text, f"label_{name}", (x, 4.34, 8), (0, 0, -1), (0, 1, 0), 0.2, PRINT)
    for side, name in ((-1, "stick_left"), (1, "stick_right")):
        concave_stick(name, side * STICK_X, STICK_Y, COLLAR_TOP, 0.97, 0.95, BALL, RUBBER)
    z = surface_z([plate], 0, -0.1)
    home = round_button("button_ps", 0, -0.1, z, 0.4, 0.1, BUTTON, edge=0.05)
    print_text("PS", "legend_button_ps", 0, -0.1, z + 0.1, 0.42, WHITE, home)
    speaker_holes(((5, 1.06), (4, 0.84), (3, 0.63)), 0.285, 0.068, plate, RECESS)


def build_sockets():
    """The extension and headset sockets below, the USB socket behind."""
    finish(slab(-0.12, -1.33, 0.1, (1.0, 0.06, 0.34), 0.025), "extension_socket", RECESS)
    finish(slab(0.66, -1.33, 0.1, (0.34, 0.06, 0.34), 0.025), "headset_socket", RECESS)
    finish(slab(0, 4.12, -1.2, (0.8, 0.06, 0.3), 0.025), "usb_socket", RECESS)


def main():
    start_empty_scene()
    plate = build_shell()
    build_edge()
    build_controls(plate)
    build_sockets()
    export(output_path(), root="pad")


main()
