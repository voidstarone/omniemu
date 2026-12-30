"""Builds the Wii U GamePad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_wiiu.py \
        -- Sources/OmniEmu/Resources/pad_wiiu.usdz

The outline and control positions are traced from a straight-on photo, the
back from two others; logos are left off. Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    capsule, circle, cross_outline, decal, even_shading, label, pockets, prism, printing, rounded_rect,
)
from modelkit import at, export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import build_cross, lathe, part_tree  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract  # noqa: E402

FACE = ("face", (0.022, 0.022, 0.024), 0.24)
SHELL = ("shell", (0.03, 0.03, 0.032), 0.5)
CONTROL = ("control", (0.018, 0.018, 0.02), 0.4)
RUBBER = ("rubber", (0.03, 0.03, 0.032), 0.7)
BEZEL = ("bezel", (0.008, 0.008, 0.009), 0.2)
GLASS = ("glass", (0.09, 0.1, 0.115), 0.12)
LENS = ("lens", (0.2, 0.21, 0.23), 0.15)
PRINT = ("print", (0.6, 0.6, 0.62), 0.5)
BLUE = ("blue", (0.1, 0.45, 0.65), 0.5)
RED = ("red", (0.45, 0.05, 0.05), 0.5)
# Turning text to face backward leaves it on its side.
ZL_ROLL = -math.pi / 2
REGULAR = "/System/Library/Fonts/Supplemental/Arial.ttf"

FRONT, PARTING = 1.15, 0.55
STICKS = {"stick_left": (-10.55, 4.05), "stick_right": (10.55, 4.05)}
WELL_RADIUS = 1.2
DPAD, REACH, ARM = (-9.47, 1.0), 1.19, 0.41
FACE_CENTER, FACE_RADIUS = (9.6, 1.04), 0.48
FACE_BUTTONS = {
    "button_x": ("X", 0, 1.02), "button_b": ("B", 0, -1.02),
    "button_y": ("Y", -1.1, 0), "button_a": ("A", 1.1, 0),
}
SMALL_BUTTONS = {"button_plus": (8.57, -1.6), "button_minus": (8.57, -2.94)}
SMALL_RADIUS = 0.33
HOME = (0, -5.26)
TV = rounded_rect(5.49, -5.26, 0.64, 0.64, 0.12)
POWER = circle(6.81, -5.26, 0.35)
SCREEN = rounded_rect(0, 0.28, 14.55, 8.55, 0.22)
GLASS_OUTLINE = rounded_rect(0, 0.23, 13.95, 7.95, 0.06)
CAMERA = capsule(0, 5.92, 7.2, 0.88)

HALF_OUTLINE = [
    (4.0, 6.82), (7.0, 6.82), (8.6, 6.75), (9.85, 6.45), (11.0, 5.82), (11.8, 4.9), (12.27, 3.7), (12.5, 2.2),
    (12.63, 0.4), (12.72, -1.8), (12.7, -3.3), (12.45, -4.5), (11.85, -5.45), (10.9, -6.12), (9.5, -6.52), (7.4, -6.72), (4.0, -6.82),
]
OUTLINE = smooth_curve([(0, 6.82)] + HALF_OUTLINE + [(0, -6.85)] + [(-x, y) for x, y in reversed(HALF_OUTLINE)])


def edge_distance(x, y):
    return polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]


def back_height(x, y):
    """Flat, with a ridge for the fingers along the top and a swelling under
    either palm."""
    ridge = 1.55 * smoothstep(3.45, 4.25, y)
    palm = np.exp(-(((np.abs(x) - 10.4) / 1.35) ** 2)) * (1 - smoothstep(0.2, 3.6, y))
    return -1.05 - np.maximum(ridge, 1.15 * palm)


def body(x, y, z):
    outline = edge_distance(x, y)
    front = intersect(outline, z - FRONT, 0.32)
    return intersect(front, back_height(x, y) - z, 0.8)


def shoulder(x, y, z):
    """L and R wrap around the upper corners."""
    edge = edge_distance(x, y)
    band = intersect(edge - 0.1, -edge - 0.95, 0.12)
    ends = np.maximum(9.0 - np.abs(x), 4.75 - y)
    return intersect(intersect(band, ends, 0.12), np.abs(z + 0.42) - 0.72, 0.16)


def trigger(x, y, z):
    """ZL and ZR on the back of the ridge, with a lip along the lower edge."""
    across, along = np.abs(np.abs(x) - 10.35) - 1.05, np.abs(y - 4.45) - 0.78
    reach = 0.22 + 0.4 * (1 - smoothstep(3.7, 4.9, y))
    return intersect(intersect(across, along, 0.2), -2.6 - reach - z, 0.16)


def wells():
    face = [circle(FACE_CENTER[0] + dx, FACE_CENTER[1] + dy, FACE_RADIUS) for _, dx, dy in FACE_BUTTONS.values()]
    small = [circle(*place, SMALL_RADIUS) for place in SMALL_BUTTONS.values()]
    slits = [capsule(side * 8.6, -5.28, 0.52, 0.22) for side in (-1, 1)]
    return [cross_outline(*DPAD, REACH, ARM), circle(*HOME, 0.42), TV, POWER, *slits, *face, *small]


def case(x, y, z):
    solid = body(x, y, z)
    solid = subtract(solid, shoulder(x, y, z) - 0.05, 0.03)
    solid = subtract(solid, np.maximum(trigger(x, y, z) - 0.05, z + 1.5), 0.03)
    solid = subtract(solid, pockets(x, y, z, wells(), 0.6), 0.04)
    sticks = np.minimum(*(np.hypot(x - cx, y - cy) for cx, cy in STICKS.values()))
    solid = subtract(solid, np.maximum(sticks - WELL_RADIUS, 0.1 - z), 0.12)
    # Screen and camera lie a little below the face.
    return subtract(solid, pockets(x, y, z, [SCREEN, CAMERA], FRONT - 0.06, 0.02), 0.02)


def build_case():
    def face(x, y, z):
        return intersect(case(x, y, z), PARTING + 0.02 - z, 0.03)

    def back(x, y, z):
        return intersect(case(x, y, z), z - PARTING + 0.02, 0.03)

    low, high = (-13.1, -7.2, -3.3), (13.1, 7.2, 1.5)
    front = finish(mesh_field(face, (low[0], low[1], 0.3), high, 0.06, 14_000), "body", FACE)
    rear = finish(mesh_field(back, low, (high[0], high[1], 0.8), 0.08, 11_000), "body_back", SHELL)
    even_shading(rear)
    return even_shading(front)


def print_on_top(text, x, z, part):
    """Lettering lying on the upper surface of `part`, tilted with it."""
    origin = at(x, 10, z) - part.matrix_world.translation
    hit, normal, _, _ = part_tree(part).ray_cast(origin, at(0, -1, 0))
    place = hit + part.matrix_world.translation + normal * 0.012
    printing(text, place.x, place.z, -place.y, 0.45, PRINT, part, normal=(normal.x, normal.z, -normal.y))


def build_top_edge():
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        ends = sorted((side * 8.7, side * 13.0))
        cap = mesh_field(shoulder, (ends[0], 4.4, -1.4), (ends[1], 7.2, 0.6), 0.05, 2_000)
        cap = finish(cap, f"shoulder_{suffix}", CONTROL)
        print_on_top(letter, side * 9.6, -0.42, cap)

        def lever(x, y, z):
            return np.maximum(trigger(x, y, z), z + 1.55)

        ends = sorted((side * 9.0, side * 11.7))
        cap = finish(mesh_field(lever, (ends[0], 3.4, -3.6), (ends[1], 5.5, -1.3), 0.05, 2_000), f"trigger_{suffix}", CONTROL)
        printing(f"Z{letter}", side * 10.0, 4.95, -2.86, 0.4, PRINT, cap, normal=(0, 0, -1), roll=ZL_ROLL)


def build_screen():
    top = FRONT - 0.06
    finish(prism(SCREEN, top - 0.2, top + 0.02, 0.02), "screen_frame", BEZEL)
    finish(prism(GLASS_OUTLINE, top - 0.1, top + 0.035, 0.01), "screen", GLASS)
    bar = finish(prism(CAMERA, top - 0.2, top + 0.04, 0.03), "camera_bar", FACE)
    decal(circle(0, 5.92, 0.31), bar, BEZEL)
    decal(circle(0, 5.92, 0.2), bar, LENS, 0.02)


def build_stick(name, x, y):
    finish(lathe([(1.2, 0.1), (1.12, 0.12), (0.02, 0.12)], x, y, 0), f"well_{name}", CONTROL)
    neck = [(0.95, 0.12), (0.92, 0.45), (0.75, 0.75), (0.5, 0.95), (0.45, 1.3), (0.02, 1.3)]
    finish(lathe(neck, x, y, 0), f"ball_{name}", CONTROL)
    cap = [
        (0.45, 1.1), (0.8, 1.28), (0.93, 1.38), (0.97, 1.5), (0.94, 1.63), (0.84, 1.71), (0.74, 1.72),
        (0.66, 1.67), (0.4, 1.63), (0.02, 1.62),
    ]
    finish(lathe(cap, x, y, 0), name, RUBBER)


def bars(cap, x, y, is_plus, size=0.27, width=0.045):
    decal(rounded_rect(x, y, size, width, 0.01), cap, PRINT)
    if is_plus:
        decal(rounded_rect(x, y, width, size, 0.01), cap, PRINT, 0.013)


def build_buttons(body_front):
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.3)
    for name, dx, dy in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        size = (0.045, 0.42) if dx == 0 else (0.42, 0.045)
        decal(rounded_rect(DPAD[0] + dx * 0.66, DPAD[1] + dy * 0.66, *size, 0.01), bpy.data.objects[f"dpad_{name}"], PRINT)
    for name, (letter, dx, dy) in FACE_BUTTONS.items():
        x, y = FACE_CENTER[0] + dx, FACE_CENTER[1] + dy
        cap = finish(prism(circle(x, y, FACE_RADIUS), FRONT - 0.5, FRONT + 0.26, 0.09, 4), name, CONTROL)
        label(letter, x, y, 0.46, cap, PRINT, font=REGULAR)
    for name, (x, y) in SMALL_BUTTONS.items():
        cap = finish(prism(circle(x, y, SMALL_RADIUS), FRONT - 0.5, FRONT + 0.16, 0.06), name, CONTROL)
        bars(cap, x, y, name == "button_plus")
        label("START" if name == "button_plus" else "SELECT", x, y - 0.64, 0.24, body_front, PRINT, font=REGULAR)
    build_bottom_row(body_front)


def build_bottom_row(body_front):
    x, y = HOME
    finish(lathe([(0.55, -0.1), (0.55, 0.03), (0.45, 0.04), (0.44, -0.1)], x, y, FRONT), "home_ring", CONTROL)
    home = finish(prism(circle(x, y, 0.42), FRONT - 0.5, FRONT + 0.1, 0.05), "button_home", CONTROL)
    decal([(x, y + 0.25), (x - 0.27, y + 0.01), (x + 0.27, y + 0.01)], home, PRINT)
    decal(rounded_rect(x, y - 0.09, 0.36, 0.24, 0.01), home, PRINT)
    decal(rounded_rect(x, y - 0.13, 0.11, 0.15, 0.01), home, CONTROL, 0.02)
    television = finish(prism(TV, FRONT - 0.5, FRONT + 0.1, 0.05), "tv_control", CONTROL)
    label("TV", 5.49, -5.26, 0.34, television, BLUE, font=REGULAR)
    power = finish(prism(POWER, FRONT - 0.5, FRONT + 0.06, 0.05), "power", CONTROL)
    decal(circle(6.81, -5.26, 0.16), power, RED)
    decal(circle(6.81, -5.26, 0.115), power, CONTROL, 0.02)
    for text, at_x in (("HOME", 0), ("TV CONTROL", 5.3), ("POWER", 6.95)):
        label(text, at_x, -6.08, 0.2, body_front, PRINT, font=REGULAR)
    # Where figures are laid down to be read.
    decal(rounded_rect(-9.55, -2.32, 1.06, 0.68, 0.12), body_front, PRINT)
    decal(rounded_rect(-9.55, -2.32, 0.97, 0.59, 0.09), body_front, FACE, 0.02)


def main():
    start_empty_scene()
    front = build_case()
    build_top_edge()
    build_screen()
    build_buttons(front)
    for name, place in STICKS.items():
        build_stick(name, *place)
    export(output_path(), root="pad")


main()
