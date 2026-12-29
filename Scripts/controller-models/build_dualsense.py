"""Builds the white and black launch DualSense as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_dualsense.py \
        -- Sources/OmniEmu/Resources/pad_dualsense.usdz

Outline and controls are traced from front and back photos, corrected for
the tilt of the camera. Logos are left off, so the PS button is lettered PS.
"""

import math
import os
import sys

import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, output_path, slab, start_empty_scene  # noqa: E402
from partskit import surface_z  # noqa: E402
from playstationkit import (  # noqa: E402
    build_pair, concave_stick, direction_key, direction_keys, filled, flat_distance, lever_field, mark_on, mirrored,
    pillow, print_on, rotated, rounded, rounded_box, speaker_holes,
)
from sdfkit import intersect, mesh_field, smooth_curve, smoothstep, subtract  # noqa: E402
from sonykit import DIRECTIONS, arrow, face_buttons, flatten_shading, key, print_text, shifted  # noqa: E402

WHITE = ("shell_white", (0.76, 0.77, 0.79), 0.45)
BLACK = ("shell_black", (0.016, 0.016, 0.018), 0.45)
CLEAR = ("key_clear", (0.55, 0.56, 0.58), 0.12)
WELL = ("key_gap", (0.09, 0.09, 0.1), 0.5)
SHOULDER = ("shoulder", (0.018, 0.018, 0.02), 0.35)
RUBBER = ("rubber", (0.03, 0.03, 0.032), 0.8)
BALL = ("ball", (0.01, 0.01, 0.011), 0.25)
RECESS = ("recess", (0.002, 0.002, 0.002), 0.7)
SYMBOL = ("legend_grey", (0.12, 0.12, 0.13), 0.45)
PRINT = ("print", (0.35, 0.35, 0.36), 0.5)
MUTE = ("mute", (0.2, 0.2, 0.21), 0.35)
LIGHT = ("light_strip", (0.06, 0.28, 0.95), 0.3)
CONTACT = ("contact", (0.75, 0.5, 0.12), 0.35)

PAD_X, PAD_Y = 4.87, 2.88
STICK_X, STICK_Y = 2.5, 0.78
WELL_RADIUS = 1.05
CREATE_X, CREATE_Y, CREATE_LEAN = 3.68, 4.6, math.radians(8)
PS_Y, MUTE_Y = 0.9, -0.1
SEAM = 0.04

UPPER_HALF = [
    (1.5, 5.78), (3.0, 5.72), (3.8, 5.74), (4.6, 5.7), (5.1, 5.62), (5.55, 5.47), (5.92, 5.26), (6.22, 4.98),
    (6.56, 4.45), (6.83, 3.83), (7.16, 2.93), (7.42, 2.05), (7.68, 0.92), (7.86, -0.2), (7.97, -1.42), (8.0, -2.24),
    (7.94, -3.0), (7.85, -3.55), (7.68, -4.0),
]
FRONT_OUTLINE = mirrored(5.8, UPPER_HALF + [
    (7.5, -4.22), (7.3, -4.36), (6.66, -4.64), (5.95, -4.95), (5.88, -4.96),
    (5.86, -4.86), (5.76, -4.5), (5.52, -3.9), (5.18, -3.1), (4.84, -2.34), (4.5, -1.68), (4.1, -1.22), (3.5, -1.02),
    (2.5, -1.02), (1.2, -1.08),
], -1.1)
BACK_OUTLINE = mirrored(5.3, [(x, y - 0.42 * (1 - smoothstep(3.3, 4.2, x))) if y > 5 else (x, y) for x, y in UPPER_HALF] + [
    (7.5, -4.1), (7.3, -4.18), (6.66, -4.42), (5.95, -4.7), (5.84, -4.72),
    (5.74, -4.6), (5.5, -4.25), (5.16, -3.75), (4.8, -3.0), (4.48, -2.3), (4.18, -1.65), (3.85, -1.17), (3.4, -0.96),
    (2.5, -0.98), (1.2, -1.02),
], -1.04)

# Inner edge of the white wings, closed far outside the pad.
WING_OUTLINE = np.array(smooth_curve([
    (3.36, 6.6), (3.34, 5.6), (3.26, 4.8), (3.15, 4.0), (3.0, 3.2), (2.93, 2.85), (3.0, 2.5), (3.3, 2.08), (3.75, 1.52),
    (4.2, 0.86), (4.7, -0.06), (5.17, -1.1), (5.6, -2.18), (5.97, -3.24), (6.17, -3.85), (6.38, -4.22), (6.72, -4.5), (7.1, -4.7),
], 6)[:-12].tolist() + [(7.4, -6.0), (9.5, -6.0), (9.5, 7.0), (3.36, 7.0)])
TOUCHPAD_HALF = [(3.17, 6.6), (3.13, 5.5), (3.02, 4.5), (2.86, 3.6), (2.72, 3.0), (2.5, 2.6), (2.15, 2.42), (1.2, 2.38)]
TOUCHPAD_OUTLINE = mirrored(6.7, TOUCHPAD_HALF, 2.36)

BUMPER_OUTLINE = smooth_curve([
    (3.8, 4.4), (3.8, 5.2), (3.84, 5.76), (4.4, 5.85), (5.0, 5.79), (5.58, 5.56), (5.85, 5.36), (5.9, 5.0), (5.9, 4.4),
])
# Trigger seen from the side as (z, y): convex, dropping to a blunt lip.
TRIGGER_PROFILE = smooth_curve([
    (-0.98, 4.4), (-0.98, 5.3), (-1.2, 5.52), (-1.7, 5.46), (-2.3, 5.16), (-2.85, 4.82), (-3.3, 4.62), (-3.5, 4.42),
    (-3.4, 4.2), (-3.0, 3.85), (-2.55, 3.35), (-2.1, 2.95), (-1.4, 2.9),
])


def grip_drop(y):
    """0 on the face, growing to 1 at the tips of the grips."""
    return np.clip((1.8 - y) / 7.0, 0, 1) ** 1.4


def grip_weight(x, y):
    """1 in the grips and 0 in the middle of the pad."""
    return smoothstep(2.3, 5.0, np.abs(x) + 0.1 * y)


def tip_weight(y):
    """1 at the cut ends of the grips, where the edges are crisper."""
    return smoothstep(-3.6, -5.0, y)


def inner_side(x, y):
    """1 along the edge the grips turn to each other."""
    return smoothstep(0.6, -0.6, np.abs(x) - 4.6 + (y + 1.0) * 0.36) * smoothstep(0.2, -1.2, y)


def front_surface(x, y):
    height = 1.0 - 2.9 * grip_drop(y) * grip_weight(x, y)
    # Craters around the sticks and a lower face between them.
    away = np.hypot(np.abs(x) - STICK_X, y - STICK_Y)
    middle = smoothstep(3.6, 1.8, np.abs(x)) * smoothstep(2.6, 1.6, y)
    height = height - 0.3 * middle + (0.1 + 0.3 * middle) * smoothstep(2.05, 1.2, away)
    radius = 1.25 - 0.45 * smoothstep(3.6, 2.8, np.abs(x)) - 0.75 * inner_side(x, y)
    return height, radius * (1 - 0.7 * tip_weight(y))


def back_surface(x, y):
    grip = grip_weight(x, y)
    height = -1.4 - grip * (0.2 + 2.0 * smoothstep(3.4, -4.4, y))
    return height, (0.8 + 0.5 * grip) * (1 - 0.65 * tip_weight(y))


def body(x, y, z):
    return pillow(FRONT_OUTLINE, BACK_OUTLINE, front_surface(x, y), back_surface(x, y), x, y, z, (0.2, -1.5))


def bumper_region(x, y, z):
    sides = flat_distance(BUMPER_OUTLINE, np.abs(x), y)
    return rounded(rounded(sides, z - 0.12, 0.12), -0.88 - z, 0.06)


def trigger_reach(y, z):
    narrow = 0.43 * smoothstep(-1.4, -3.5, z) + 0.22 * smoothstep(4.2, 2.9, y)
    return 1.04 - narrow, 1.02 - narrow


trigger = lever_field(TRIGGER_PROFILE, 4.86, trigger_reach, 0.36)


def touchpad_edge(x, y):
    return flat_distance(TOUCHPAD_OUTLINE, x, y)


def wing_edge(x, y):
    return flat_distance(WING_OUTLINE, np.abs(x), y)


def shell(x, y, z):
    solid = body(x, y, z)
    well = np.hypot(np.abs(x) - STICK_X, y - STICK_Y) - WELL_RADIUS
    solid = subtract(solid, np.maximum(well, 0.2 - z), 0.09)
    solid = subtract(solid, bumper_region(x, y, z) - 0.05, 0.03)
    return subtract(solid, trigger(x, y, z) - 0.08, 0.04)


def parting(x, y):
    """Height of the seam between the front and the back shell."""
    return -0.3 - 2.15 * grip_drop(y) * grip_weight(x, y)


def front_region(x, y, z):
    """Everything above the seam, and the skin of the cut ends of the grips,
    which the black middle wraps around."""
    above_cut = (y + 4.8) * 0.92 - (np.abs(x) - 6.28) * 0.39
    return np.minimum(parting(x, y) - z, np.maximum(above_cut - 0.38, -wing_edge(x, y)))


def build_shell():
    """Meshes the white back and wings and the black middle; returns the
    wings and the middle."""
    low, high = (-8.3, -5.3, -4.0), (8.3, 6.0, 1.4)

    def back(x, y, z):
        return intersect(shell(x, y, z), -front_region(x, y, z) + SEAM / 2, 0.08)

    def front(x, y, z):
        return intersect(shell(x, y, z), front_region(x, y, z) + SEAM / 2, 0.08)

    def wing(x, y, z):
        return intersect(front(x, y, z), wing_edge(x, y) + SEAM / 2, 0.09)

    def middle(x, y, z):
        # Sits a touch below the white parts around it.
        solid = np.maximum(front(x, y, z), body(x, y, z) + 0.03)
        solid = intersect(solid, SEAM / 2 - wing_edge(x, y), 0.05)
        return subtract(solid, np.maximum(touchpad_edge(x, y) - 0.05, -0.1 - z), 0.02)

    rear = finish(mesh_field(back, low, high, 0.07, 9_500), "body_back", WHITE)
    wings = build_pair(wing, "body_wing", (2.7, -5.3, -3.6), (8.3, 6.0, 1.4), WHITE, 0.055, 5_500)
    plate = finish(mesh_field(middle, (-7.1, -5.3, -4.0), (7.1, 6.0, 1.4), 0.055, 9_900), "body_middle", BLACK)
    for part in (rear, plate, *wings.values()):
        flatten_shading(part)
    return wings, plate


def build_edge():
    """Touchpad with its light strips, L1, R1, L2 and R2."""
    def pad(x, y, z):
        return rounded(rounded(body(x, y, z) - 0.03, touchpad_edge(x, y), 0.1), -0.05 - z, 0.05)

    def light(x, y, z):
        ring = np.maximum(touchpad_edge(x, y) - 0.15, 0.055 - touchpad_edge(x, y))
        return np.maximum(np.maximum(body(x, y, z) + 0.005, ring), np.maximum(y - 5.2, 0.2 - z))

    finish(mesh_field(pad, (-3.4, 2.1, -0.2), (3.4, 6.1, 1.4), 0.05, 2_800), "touchpad", WHITE)
    finish(mesh_field(light, (-3.4, 2.1, 0), (3.4, 5.4, 1.3), 0.04, 1_400), "light_strip", LIGHT)
    bumpers = build_pair(bumper_region, "shoulder", (3.6, 4.2, -1.0), (6.1, 6.0, 0.3), SHOULDER, 0.045, 1_600)
    triggers = build_pair(trigger, "trigger", (3.6, 2.7, -3.7), (6.1, 5.7, -0.8), SHOULDER, 0.05, 1_800)
    for suffix, letter, side in (("left", "L", -1), ("right", "R", 1)):
        for parts, digit, z in ((bumpers, "1", -0.45), (triggers, "2", -1.75)):
            part = parts[suffix]
            print_on(
                part, letter + digit, f"legend_{part.name}", (side * 4.6, 8, z), (0, -1, 0), (0, 0, -1), 0.36, PRINT, True,
            )


def build_wing_controls(wings):
    """Direction keys, face buttons, Create and Options."""
    z = surface_z([wings["left"]], -PAD_X, PAD_Y)
    keys = direction_keys(direction_key(1.33, 0.3, 0.46, 0.75, 0.2, 0.01), -PAD_X, PAD_Y, z, 0.2, CLEAR, edge=0.14)
    for name, (dx, dy) in DIRECTIONS.items():
        gap = shifted(rotated(direction_key(1.38, 0.23, 0.51, 0.77, 0.2, 0.01), math.atan2(-dx, dy)), -PAD_X, PAD_Y)
        finish(filled(gap, 0, 0, z, 0.012), f"gap_dpad_{name}", WELL)
        x, y = -PAD_X + dx * 1.02, PAD_Y + dy * 1.02
        mark = filled(arrow(0.11, (dx, dy)), x, y, surface_z([keys[name]], x, y), 0.012)
        finish(mark, f"legend_dpad_{name}", SYMBOL, keys[name])
    for index, (dx, dy) in enumerate(DIRECTIONS.values()):
        ring = filled(rounded_box(0.55, 0.55, 0.55, steps=10), PAD_X + dx * 1.11, PAD_Y + dy * 1.11, z, 0.01)
        finish(ring, f"gap_face_{index}", WELL)
    face_buttons(PAD_X, PAD_Y, z, 1.11, 0.5, 0.2, CLEAR, 0.25, 0.045, SYMBOL)
    for name, side, suffix in (("button_select", -1, "left"), ("button_start", 1, "right")):
        build_menu_key(wings[suffix], name, side)


def build_menu_key(wing, name, side):
    """A small leaning pill with its symbol printed above: rays for Create,
    three bars for Options."""
    x, lean = side * CREATE_X, -side * CREATE_LEAN
    z = surface_z([wing], x, CREATE_Y)
    finish(filled(shifted(rotated(rounded_box(0.27, 0.4, 0.26), lean), x, CREATE_Y), 0, 0, z, 0.01), f"gap_{name}", WELL)
    key(shifted(rotated(rounded_box(0.22, 0.35, 0.215), lean), x, CREATE_Y), z, 0.12, name, WHITE, edge=0.07, triangles=600)
    if side < 0:
        lines = [[(d * 0.07, -0.05), (d * 0.15, 0.09)] for d in (-1, 0, 1)]
    else:
        lines = [[(-0.12, h), (0.12, h)] for h in (-0.08, 0, 0.08)]
    for index, line in enumerate(lines):
        mark = mark_on(wing, rotated(line, lean), 0.03, x + side * 0.1, CREATE_Y + 0.58, closed=False)
        finish(mark, f"label_{name}_{index}", SYMBOL)


def build_middle(plate):
    """Sticks, PS button, mute button, speaker and sockets."""
    rim = 1.1
    for side, name in ((-1, "stick_left"), (1, "stick_right")):
        concave_stick(name, side * STICK_X, STICK_Y, rim, 0.92, 0.9, BALL, RUBBER)
    z = surface_z([plate], 0, PS_Y)
    home = key(rounded_box(0.5, 0.34, 0.3, 0, PS_Y), z, 0.1, "button_ps", BALL, edge=0.05, triangles=700)
    print_text("PS", "legend_button_ps", 0, PS_Y, z + 0.1, 0.44, PRINT, home)
    z = surface_z([plate], 0, MUTE_Y)
    key(rounded_box(0.39, 0.12, 0.115, 0, MUTE_Y), z, 0.07, "button_mute", MUTE, edge=0.04, triangles=500)
    build_microphone_mark(plate)
    speaker_holes(((5, 1.95), (4, 1.7)), 0.29, 0.075, plate, RECESS)
    finish(slab(0, -1.08, 0.0, (1.9, 0.05, 0.34), 0.02), "charging_port", RECESS)
    finish(slab(0, 5.2, -0.95, (0.85, 0.3, 0.28), 0.12), "usb_socket", RECESS)
    for x in (-0.72, -0.5, 0.5, 0.72):
        finish(disc(x, -1.11, 0.0, 0.06, 0.03, 0.01, Vector((0, -1, 0)), 10), "contact", CONTACT)


def build_microphone_mark(plate):
    """The crossed-out microphone printed under the mute button."""
    y = MUTE_Y - 0.42
    lines = {
        "capsule": (rounded_box(0.05, 0.09, 0.05, 0, 0.03, 3), True),
        "stand": ([(-0.09, 0.0), (-0.06, -0.09), (0.06, -0.09), (0.09, 0.0)], False),
        "strike": ([(-0.12, -0.12), (0.12, 0.14)], False),
    }
    for name, (points, closed) in lines.items():
        finish(mark_on(plate, points, 0.022, 0, y, closed), f"label_mute_{name}", PRINT)


def main():
    start_empty_scene()
    wings, plate = build_shell()
    build_edge()
    build_wing_controls(wings)
    build_middle(plate)
    export(output_path(), root="pad")


main()
