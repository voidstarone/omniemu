"""Builds the white Wii Classic Controller and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_wii_classic.py \
        -- Sources/OmniEmu/Resources/pad_wii_classic.usdz

The face is traced from a straight-on photo; the shoulder buttons and the
back are measured on photos of the back. The maker's wordmarks are left
off. Units are centimetres.
"""

import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    FUTURA, circle, cross_outline, decal, even_shading, label, pockets, prism, rounded_rect, tube,
)
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import Photo, cap, octagon_distance  # noqa: E402
from partskit import build_cross, lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve, subtract  # noqa: E402

SHELL = ("shell", (0.76, 0.77, 0.78), 0.3)
CONTROL = ("control", (0.7, 0.71, 0.72), 0.35)
STICK = ("stick", (0.66, 0.66, 0.64), 0.6)
CABLE = ("cable", (0.6, 0.61, 0.62), 0.5)
CLEAR = ("clear", (0.42, 0.43, 0.5), 0.12)
PRINT = ("print", (0.25, 0.26, 0.28), 0.5)
BLUE = ("blue", (0.1, 0.36, 0.78), 0.4)

PHOTO = Photo(origin=(959, 518), pixels_per_cm=128)
FRONT, BACK = 0.95, -1.5
WELL_FLOOR = FRONT - 0.25

RIGHT_EDGE = [
    (1090, 105), (1240, 95), (1390, 95), (1520, 114), (1650, 172), (1740, 252), (1800, 360), (1828, 480),
    (1825, 575), (1798, 680), (1740, 780), (1650, 862), (1530, 918), (1390, 942), (1240, 936), (1090, 918),
]
LEFT_EDGE = [(2 * 959 - x, y) for x, y in reversed(RIGHT_EDGE)]
OUTLINE = smooth_curve(PHOTO.points([(959, 111)] + RIGHT_EDGE + [(959, 910)] + LEFT_EDGE), 6)

DPAD, REACH, ARM = PHOTO.point(428, 406), 1.17, 0.375
FACE_RADIUS = PHOTO.length(65)
FACE_BUTTONS = {
    "button_x": PHOTO.point(1485, 284), "button_y": PHOTO.point(1319, 406),
    "button_a": PHOTO.point(1654, 405), "button_b": PHOTO.point(1485, 531),
}
SMALL_RADIUS = PHOTO.length(37)
SMALL_BUTTONS = {
    "button_minus": (PHOTO.point(827, 405), "SELECT"), "button_home": (PHOTO.point(956, 405), "HOME"),
    "button_plus": (PHOTO.point(1085, 405), "START"),
}
STICKS = {"stick_left": PHOTO.point(723, 680), "stick_right": PHOTO.point(1188, 680)}
GATE, GATE_RIM = PHOTO.length(136), PHOTO.length(150)

# Measured on the back, from the middle outward.
SHOULDER_SPAN, SHOULDER_DEPTH = (3.05, 5.5), (-0.95, 0.2)
Z_CENTER, Z_HALF_LENGTH, Z_RADIUS, Z_DEPTH = 1.6, 0.18, 0.3, -0.4
BACK_SLOTS = [(2.1, 2.0, 0.36), (-1.05, 1.6, 0.38)]
BACK_SCREWS = [(-1.9, 2.0), (1.9, 2.0), (0, -2.1)]


def outline(x, y):
    return polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]


def shoulder(side):
    """L or R: a key along the top edge, behind the face."""
    inner, outer = SHOULDER_SPAN
    low, high = SHOULDER_DEPTH

    def key(x, y, z):
        along = np.maximum(inner - x * side, x * side - outer)
        depth = np.maximum(low - z, z - high)
        solid = intersect(intersect(outline(x, y) - 0.07, along, 0.2), depth, 0.18)
        return np.maximum(solid, 1.2 - y)
    return key


def z_button(side):
    """ZL or ZR: a small oval pushed down into the top edge."""
    def key(x, y, z):
        across = np.maximum(np.abs(x - side * Z_CENTER) - Z_HALF_LENGTH, 0)
        oval = np.hypot(across, z - Z_DEPTH) - Z_RADIUS
        return np.maximum(intersect(oval, y - 3.4, 0.1), 2.6 - y)
    return key


def shell(x, y, z):
    edge = outline(x, y)
    solid = intersect(intersect(edge, z - FRONT, 0.2), BACK - z, 1.45)
    wells = [cross_outline(*DPAD, REACH, ARM)]
    wells += [circle(*place, FACE_RADIUS) for place in FACE_BUTTONS.values()]
    wells += [circle(*place, SMALL_RADIUS) for place, _ in SMALL_BUTTONS.values()]
    solid = subtract(solid, pockets(x, y, z, wells, WELL_FLOOR, 0.035), 0.03)
    home = circle(*SMALL_BUTTONS["button_home"][0], SMALL_RADIUS + 0.09)
    solid = subtract(solid, pockets(x, y, z, [home], FRONT - 0.06, 0), 0.03)
    for cx, cy in STICKS.values():
        # The rim slopes down to the gate itself.
        slope = GATE + (GATE_RIM - GATE) * np.clip((z - FRONT + 0.16) / 0.16, 0, 1)
        gate = octagon_distance(x - cx, y - cy, 1.0) + 0.9239 - slope * 0.9239
        solid = subtract(solid, np.maximum(gate, FRONT - 0.85 - z), 0.02)
    seam = np.maximum(np.abs(z - 0.5) - 0.025, -0.06 - edge)
    solid = subtract(solid, seam, 0.02)
    for cy, width, height in BACK_SLOTS:
        slot = np.maximum(np.abs(x) - width / 2, np.abs(y - cy) - height / 2)
        solid = subtract(solid, np.maximum(slot, z - BACK - 0.35), 0.02)
    for cx, cy in BACK_SCREWS:
        solid = subtract(solid, np.maximum(np.hypot(x - cx, y - cy) - 0.17, z - BACK - 0.3), 0.02)
    for side in (-1, 1):
        solid = subtract(solid, shoulder(side)(x, y, z) - 0.04, 0.03)
        solid = subtract(solid, z_button(side)(x, y, z) - 0.04, 0.03)
    return solid


def build_face(body):
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.26)
    for name, dx, dy in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        width, height = (0.055, 0.42) if dx == 0 else (0.42, 0.055)
        bar = rounded_rect(DPAD[0] + dx * 0.68, DPAD[1] + dy * 0.68, width, height, 0.02)
        decal(bar, bpy.data.objects[f"dpad_{name}"], PRINT)
    for name, (x, y) in FACE_BUTTONS.items():
        is_clear = name in ("button_a", "button_b")
        button = cap(x, y, FRONT, FACE_RADIUS, 0.2, crown=0.1 if is_clear else 0.03, edge=0.08)
        finish(button, name, CLEAR if is_clear else CONTROL)
        label(name[-1], x, y, 0.6, button, PRINT, font=FUTURA)
    for name, ((x, y), text) in SMALL_BUTTONS.items():
        rise = 0.05 if name == "button_home" else 0.12
        button = finish(prism(circle(x, y, SMALL_RADIUS), WELL_FLOOR, FRONT + rise, 0.05), name, CONTROL)
        if name == "button_home":
            decal([(x, y + 0.17), (x - 0.18, y + 0.02), (x + 0.18, y + 0.02)], button, BLUE)
            decal(rounded_rect(x, y - 0.05, 0.25, 0.18, 0.01), button, BLUE)
            decal(rounded_rect(x, y - 0.05, 0.09, 0.08, 0.01), button, CONTROL, 0.018)
        else:
            decal(rounded_rect(x, y, 0.24, 0.045, 0.01), button, PRINT)
        if name == "button_plus":
            decal(rounded_rect(x, y, 0.045, 0.24, 0.01), button, PRINT)
        label(text, x, PHOTO.point(0, 474)[1], 0.25, body, PRINT, font=FUTURA)


def build_stick(name, x, y):
    dish = [(0.98, -0.75), (0.95, -0.5), (0.86, -0.28), (0.7, -0.12), (0.5, -0.02), (0.02, 0.0)]
    finish(lathe(dish, x, y, FRONT), f"ball_{name}", SHELL)
    top = [
        (0.45, -0.2), (0.47, 0.32), (0.6, 0.42), (0.71, 0.53), (0.74, 0.63), (0.72, 0.73), (0.65, 0.8),
        (0.57, 0.82), (0.53, 0.8), (0.51, 0.77), (0.3, 0.78), (0.02, 0.78),
    ]
    finish(lathe(top, x, y, FRONT), name, STICK)


def build_shoulders():
    inner, outer = SHOULDER_SPAN
    for side, l_name, z_name in ((-1, "shoulder_left", "trigger_left"), (1, "shoulder_right", "trigger_right")):
        xs = sorted((side * (inner - 0.1), side * (outer + 0.1)))
        low, high = (xs[0], 1.1, SHOULDER_DEPTH[0] - 0.1), (xs[1], 3.5, SHOULDER_DEPTH[1] + 0.1)
        finish(mesh_field(shoulder(side), low, high, 0.04, 1_800), l_name, CONTROL)
        reach = Z_HALF_LENGTH + Z_RADIUS + 0.1
        low = (side * Z_CENTER - reach, 2.5, Z_DEPTH - 0.4)
        high = (side * Z_CENTER + reach, 3.5, Z_DEPTH + 0.4)
        finish(mesh_field(z_button(side), low, high, 0.03, 1_200), z_name, CONTROL)
    finish(prism(rounded_rect(0, 3.0, 0.26, 0.65, 0.06), Z_DEPTH - 0.3, Z_DEPTH + 0.1, 0.04), "clip_release", SHELL)


def main():
    start_empty_scene()
    body = finish(mesh_field(shell, (-7.0, -3.6, BACK - 0.1), (7.0, 3.6, FRONT + 0.1), 0.05, 16_000), "body", SHELL)
    even_shading(body)
    build_face(body)
    for name, place in STICKS.items():
        build_stick(name, *place)
    build_shoulders()
    finish(tube([(0.05, -2.7, 0.1), (0.05, -3.4, 0.1), (0.06, -4.0, 0.08), (0.08, -4.6, 0.05)], 0.19), "cable", CABLE)
    export(output_path(), root="pad")


main()
