"""Builds the indigo GameCube pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gamecube.py \
        -- Sources/OmniEmu/Resources/pad_gamecube.usdz

Traced from straight-on photos of the front, back and both sides of a
DOL-003, in the pixels of the front view. The console's wordmark is left
off. Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import (  # noqa: E402
    Photo, arc, blend, cable, cap, circle, cross, dpad_arrows, even_shading, flat, label_control,
    lettering, loft, octagon_distance, screw_holes, shapes, srgb, stamp, strokes,
)
from partskit import build_cross, lathe, surface_z  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract,
)

SHELL = ("shell", srgb("#41319a"), 0.4)
SHELL_BACK = ("shell_back", srgb("#3d2e92"), 0.42)
ENGRAVING = ("engraving", srgb("#2c2163"), 0.6)
WELL = ("well", srgb("#15102e"), 0.8)
CABLE = ("cable", srgb("#1b1b1d"), 0.6)
GREY, GREY_INK = ("grey", srgb("#c3c4c6"), 0.4), ("legend_grey", srgb("#87888c"), 0.5)
WHITE = ("trigger_grey", srgb("#d3d5d7"), 0.35)
GREEN, GREEN_INK = ("button_green", srgb("#22aca2"), 0.25), ("legend_green", srgb("#0b6d67"), 0.4)
RED, RED_INK = ("button_red", srgb("#d5132c"), 0.25), ("legend_red", srgb("#7d0718"), 0.4)
YELLOW, YELLOW_INK = ("stick_yellow", srgb("#ffc414"), 0.4), ("legend_yellow", srgb("#a86f00"), 0.5)
BLUE, BLUE_INK = ("button_blue", srgb("#2b3fd0"), 0.3), ("legend_blue", srgb("#141f7c"), 0.4)

PHOTO = Photo(origin=(638, 400), pixels_per_cm=79)
# The pods stand proud of the bridge between them.
POD_Z, BRIDGE_Z = 1.15, 0.72
CUT = 0.2

STICK_AT = PHOTO.point(300, 318)
C_AT = PHOTO.point(817, 565)
DPAD_AT = PHOTO.point(454, 565)
A_AT, B_AT, START_AT = PHOTO.point(970, 320), PHOTO.point(846, 384), PHOTO.point(635, 326)
FACE_DISH_AT = PHOTO.point(972, 318)
STICK_GATE, C_GATE = 1.1, 1.13
ROUND_BUTTONS = {
    "a": (A_AT, 0.83, 0.42, GREEN, GREEN_INK), "b": (B_AT, 0.52, 0.32, RED, RED_INK),
    "start": (START_AT, 0.33, 0.2, WHITE, GREY_INK),
}
# X and Y wrap round A: middle of the bean, and the way its back faces.
BEANS = {"x": (PHOTO.point(1094, 296), 10), "y": (PHOTO.point(938, 203), 100)}
BEAN_BEND, BEAN_SWEEP, BEAN_HALF_WIDTH = 0.85, 34, 0.375

# Outline of the left pod, clockwise from its top, in the photo's pixels.
POD = smooth_curve(PHOTO.points([
    (262, 126), (330, 126), (395, 146), (450, 186), (488, 245), (502, 310), (503, 365), (518, 412), (556, 465),
    (582, 510), (590, 562), (578, 620), (540, 672), (478, 700), (415, 694), (360, 658), (328, 604), (302, 555),
    (258, 517), (195, 478), (143, 420), (113, 350), (106, 275), (128, 208), (182, 152),
]), steps=5)
BRIDGE = smooth_curve(PHOTO.points([
    (240, 150), (300, 118), (370, 90), (450, 66), (540, 49), (638, 43), (736, 49), (826, 66), (906, 90),
    (976, 118), (1036, 150), (1080, 300), (960, 420), (760, 402), (638, 397), (516, 402), (316, 420), (196, 300),
]), steps=5)

# Right handle as loft rows from the front, side and back views, bottom first.
HANDLE = [
    (-6.04, 5.88, 0.4, -2.67, 0.7), (-5.7, 5.86, 0.65, -2.6, 1.15), (-5.06, 5.86, 0.94, -2.5, 1.7),
    (-4.2, 5.86, 1.11, -2.3, 2.08), (-3.2, 5.82, 1.22, -2.02, 2.35), (-2.2, 5.7, 1.35, -1.75, 2.45),
    (-1.1, 5.5, 1.5, -1.4, 2.3), (0.0, 5.3, 1.58, -1.15, 2.05), (1.2, 5.05, 1.6, -1.0, 1.98),
    (2.3, 4.75, 1.5, -0.95, 1.95), (3.0, 4.4, 1.25, -0.9, 1.75),
]
HANDLE_FRONT = 0.75
# Bar joining the handles behind, as (x, centre y, half height, centre z,
# half depth); it bulges in the middle over the rumble motor.
BAR = [
    (-0.9, 2.15, 2.05, -1.6, 2.7), (0.0, 2.15, 2.05, -1.6, 2.8), (0.9, 2.15, 2.05, -1.6, 2.7),
    (1.8, 2.1, 1.98, -1.5, 2.3), (2.8, 2.0, 1.85, -1.3, 1.9), (3.8, 1.8, 1.65, -1.2, 1.75),
    (4.8, 1.5, 1.5, -1.1, 1.7), (5.6, 1.2, 1.2, -1.0, 1.5),
]
BAR_FRONT = 0.3
# Seam of the outer sides, as (y, z).
SIDE_SEAM = [(-6.0, -2.67), (-3.8, -2.2), (-1.9, -1.4), (0.0, -0.65), (2.5, -0.1), (4.4, -0.05)]
TRIGGER_AT = PHOTO.point(997, 188)
TRIGGER_FRONT, TRIGGER_BACK = -0.75, -2.75
SCREWS = [(2.65, 3.45), (-2.65, 3.45), (3.72, -1.12), (-3.72, -1.12), (6.1, -4.75), (-6.1, -4.75)]


def crater(x, y):
    """Collar rising round the main stick up to its gate."""
    away = np.hypot(x - STICK_AT[0], y - STICK_AT[1])
    return 0.5 * (1 - smoothstep(1.16, 1.75, away))


def pod_front(x, y):
    dpad = np.hypot(x - DPAD_AT[0], y - DPAD_AT[1])
    face = np.hypot(x - FACE_DISH_AT[0], y - FACE_DISH_AT[1])
    dishes = 0.12 * (1 - smoothstep(0.95, 1.15, dpad)) + 0.07 * (1 - smoothstep(1.15, 1.62, face))
    # The face leans toward the player at the bottom.
    return POD_Z - 0.035 * y + crater(x, y) - dishes


def pods(x, y, z):
    edge = flat(lambda u, v: polygon_distance(POD, -np.abs(u), v), x, y)
    return intersect(intersect(edge, z - pod_front(x, y), 0.2), -1.0 - z, 0.12)


def bridge(x, y, z):
    edge = flat(lambda u, v: polygon_distance(BRIDGE, u, v), x, y)
    return intersect(intersect(edge, z - BRIDGE_Z, 0.18), -1.2 - z, 0.5)


def solid(x, y, z):
    bar = intersect(loft(BAR, y, np.abs(x), z), z - BAR_FRONT, 0.3)
    handles = intersect(loft(HANDLE, np.abs(x), y, z), z - HANDLE_FRONT, 0.3)
    behind = blend(bar, handles, 0.7)
    return np.minimum(blend(behind, bridge(x, y, z), 0.15), pods(x, y, z))


def parting_height(x, y):
    """Seam between the shells, swinging back along the handles."""
    side = np.interp(y, *zip(*SIDE_SEAM))
    return -0.05 + (side + 0.05) * smoothstep(3.6, 4.6, np.abs(x) + 0.12 * y)


def trigger_frame(x, y):
    """Coordinates across and up a trigger, which tilts outward."""
    across, up = np.abs(x) - TRIGGER_AT[0], y - TRIGGER_AT[1]
    turn = math.radians(-18)
    return across * math.cos(turn) + up * math.sin(turn), up * math.cos(turn) - across * math.sin(turn)


def trigger_bay(x, y, z):
    """Room cut out of the shell for a trigger and its travel."""
    u, v = trigger_frame(x, y)
    return np.maximum(np.maximum(np.abs(u) - 1.24, -0.1 - v), np.maximum(z - TRIGGER_FRONT - 0.05, TRIGGER_BACK - z))


def trigger(x, y, z):
    """Analog trigger: a round-topped paddle, scooped front to back for the
    fingertip, with a tall lip at the front."""
    u, v = trigger_frame(x, y)
    front = np.clip((z - TRIGGER_BACK) / (TRIGGER_FRONT - TRIGGER_BACK), 0, 1)
    top = 1.15 + 0.35 * front - 0.6 * np.sin(np.pi * front)
    dome = ((np.abs(u) / 1.2) ** 2.4 + (np.maximum(v + 0.5, 0) / (top + 0.5)) ** 2.4) ** (1 / 2.4) - 1
    return intersect(np.maximum(dome, -0.9 - v), np.abs(z - (TRIGGER_FRONT + TRIGGER_BACK) / 2) - 1.0, 0.08)


def z_button(x, y, z):
    """Bar in the right top edge in front of the trigger."""
    (ax, ay), (bx, by) = PHOTO.point(925, 102), PHOTO.point(1082, 172)
    along = np.clip(((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2), 0, 1)
    bow = 0.05 + 0.15 * np.sin(np.pi * along)
    away = np.hypot(x - ax - along * (bx - ax), y - ay - along * (by - ay) - bow)
    return intersect(away - 0.24, np.abs(z - 0.25) - 0.4, 0.1)


def bean_distance(name, x, y):
    (cx, cy), facing = BEANS[name]
    facing = math.radians(facing)
    dx, dy = x - cx + BEAN_BEND * math.cos(facing), y - cy + BEAN_BEND * math.sin(facing)
    forward = dx * math.cos(facing) + dy * math.sin(facing)
    sideways = np.abs(dy * math.cos(facing) - dx * math.sin(facing))
    sweep = math.radians(BEAN_SWEEP)
    on_arc = np.arctan2(sideways, forward) < sweep
    end = np.hypot(forward - BEAN_BEND * math.cos(sweep), sideways - BEAN_BEND * math.sin(sweep))
    return np.where(on_arc, np.abs(np.hypot(dx, dy) - BEAN_BEND), end) - BEAN_HALF_WIDTH


def cuts(x, y, z):
    def openings(u, v):
        holes = [polygon_distance(cross(*DPAD_AT, 0.99, 0.385, 0.08), u, v)]
        holes += [np.hypot(u - cx, v - cy) - radius - 0.05 for (cx, cy), radius, *_ in ROUND_BUTTONS.values()]
        holes += [bean_distance(name, u, v) - 0.05 for name in BEANS]
        return np.minimum.reduce(holes)

    floor = np.where(np.abs(x - START_AT[0]) < 0.6, BRIDGE_Z, pod_front(x, y)) - CUT
    shallow = np.maximum(flat(openings, x, y), floor - z)
    main = octagon_distance(x - STICK_AT[0], y - STICK_AT[1], STICK_GATE)
    second = octagon_distance(x - C_AT[0], y - C_AT[1], C_GATE)
    gates = np.minimum(np.maximum(main, POD_Z - 0.05 - z), np.maximum(second, POD_Z - 0.3 - z))
    return np.minimum(shallow, gates)


def build_shell():
    low, high = (-7.4, -6.3, -4.8), (7.4, 4.9, 1.9)

    def shell(x, y, z):
        result = subtract(solid(x, y, z), cuts(x, y, z), 0.04)
        result = subtract(result, trigger_bay(x, y, z), 0.06)
        return subtract(result, z_button(x, y, z) - 0.04, 0.03)

    def face(x, y, z):
        return intersect(shell(x, y, z), parting_height(x, y) - z, 0.045)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - parting_height(x, y), 0.045)

    front_part = even_shading(finish(mesh_field(face, low, high, 0.055, 17_000), "body", SHELL))
    back_part = even_shading(finish(mesh_field(back, low, high, 0.06, 9_000), "body_back", SHELL_BACK))
    return front_part, back_part


def line_floors(front):
    """Darkens the floor of the openings so the gaps read as gaps."""
    floors = [circle(*at, radius + 0.04, 32) for at, radius, *_ in ROUND_BUTTONS.values()]
    floors.append(cross(*DPAD_AT, 0.98, 0.375, 0.07))
    stamp(shapes(floors), "wells", WELL, front, (0, 0, 0))
    # The sticks' skirts fill their gates to the corners.
    for name, (cx, cy), color in (("left", STICK_AT, GREY), ("right", C_AT, YELLOW)):
        corners = [(cx - u, cy + v) for u, v in arc(0, 0, 1.05, 90, 450, 8)[:-1]]
        stamp(shapes([corners[::-1]]), f"skirt_{name}", color, front, (0, 0, 0))


def build_buttons(front):
    for name, ((x, y), radius, rise, color, ink) in ROUND_BUTTONS.items():
        z = surface_z([front], x, y)
        button = finish(cap(x, y, z, radius, rise + CUT, 0.05, 0.1, 0.1), f"button_{name}", color)
        if name != "start":
            label_control(name.upper(), button, ink, (x, y, 0), radius * 0.42, radius * 0.72)
    for name, ((cx, cy), _) in BEANS.items():
        base = surface_z([front], cx, cy)

        def bean(x, y, z):
            top = base + CUT + 0.34 - 0.12 * ((x - cx) ** 2 + (y - cy) ** 2)
            return intersect(intersect(bean_distance(name, x, y), z - top, 0.12), base - 0.1 - z)

        low, high = (cx - 1.1, cy - 1.1, base - 0.2), (cx + 1.1, cy + 1.1, base + 0.8)
        button = finish(mesh_field(bean, low, high, 0.035, 1_500), f"button_{name}", GREY)
        label_control(name.upper(), button, GREY_INK, (cx, cy, 0), 0.3, 0.44)


def build_dpad(front):
    cx, cy = DPAD_AT
    base = surface_z([front], cx, cy) + CUT
    build_cross(cx, cy, base, 0.93, 0.32, GREY, rise=0.34)
    dpad_arrows(cx, cy, 0.62, 0.3, GREY_INK)
    hub = [(0.36, -0.1), (0.36, -0.02), (0.33, 0.0), (0.16, 0.0), (0.1, -0.015), (0.01, -0.025)]
    finish(lathe(hub, cx, cy, base + 0.255), "dpad_hub", GREY)


def build_sticks():
    cx, cy = STICK_AT
    rim = POD_Z - 0.035 * cy + 0.5
    profile = [
        (0.98, -1.1), (0.96, -0.5), (0.86, -0.38), (0.62, -0.25), (0.42, -0.16), (0.37, 0.0), (0.37, 0.4), (0.5, 0.52),
        (0.74, 0.6), (0.82, 0.68), (0.82, 0.76), (0.76, 0.83), (0.66, 0.85), (0.4, 0.82), (0.02, 0.81),
    ]
    stick = finish(lathe(profile, cx, cy, rim), "stick_left", GREY)
    rings = [mark for r in (0.64, 0.45, 0.28, 0.14) for mark in strokes(circle(cx, cy, r, 40), 0.03, closed=True)]
    stamp(shapes(rings), "legend_stick_left", GREY_INK, stick, (0, 0, 0))

    cx, cy = C_AT
    rim = POD_Z - 0.035 * cy
    profile = [
        (0.98, -0.7), (0.97, -0.24), (0.9, -0.17), (0.78, -0.1), (0.68, 0.0), (0.62, 0.12), (0.62, 0.36), (0.59, 0.44),
        (0.52, 0.49), (0.3, 0.47), (0.02, 0.46),
    ]
    stick = finish(lathe(profile, cx, cy, rim), "stick_right", YELLOW)
    label_control("C", stick, YELLOW_INK, (cx, cy, 0), 0.28, 0.46)


def build_top_edge():
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        middle = side * TRIGGER_AT[0]
        low, high = (middle - 1.7, 1.2, -3.0), (middle + 1.7, 4.8, -0.5)
        part = finish(mesh_field(trigger, low, high, 0.045, 2_200), f"trigger_{suffix}", WHITE)
        origin = (middle + side * 0.25, 0, -1.6)
        label_control(letter, part, GREY_INK, origin, 0.3, 0.5, up=(0, 0, -1))
    button = finish(mesh_field(z_button, (3.2, 2.4, -0.4), (6.1, 4.4, 0.9), 0.035, 1_200), "button_z", BLUE)
    label_control("Z", button, BLUE_INK, (4.65, 0, 0.25), 0.3, 0.36, up=(0, 0, -1))


def main():
    start_empty_scene()
    front, back = build_shell()
    line_floors(front)
    build_buttons(front)
    build_dpad(front)
    build_sticks()
    build_top_edge()
    stamp(lettering("START/PAUSE", 1.62, 0.24), "print_start", ENGRAVING, front, (*PHOTO.point(634, 271), 0))
    screw_holes(SCREWS, 0.2, WELL, back)
    finish(cable(0, 4.4, -0.1, 0.22, 0.9, 0.15), "cable", CABLE)
    export(output_path(), root="pad")


main()
