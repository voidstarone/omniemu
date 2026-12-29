"""Builds a generic racing wheel with pedals and shifter as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_wheel.py \
        -- Sources/OmniEmu/Resources/pad_wheel.usdz

It stands for every wheel the emulators offer, so it carries the controls of
all of them. Proportions of the rim, spokes and buttons are measured on a
photo of a current PlayStation wheel, those of pedals and shifter on one of a
three-pedal set; no maker's logo or name appears. The parts are laid out
facing the player, the pedals and shifter at a smaller scale below the wheel.
Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import ellipsoid, export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import blend, circle, plate, rounded_box, strokes  # noqa: E402
from partskit import build_cross, lathe  # noqa: E402
from sdfkit import intersect, mesh_field, smooth_curve, smoothstep  # noqa: E402
from segakit import flat_cap, mark, mirrored, write  # noqa: E402
from tracekit import region, settle  # noqa: E402

LEATHER = ("leather", (0.016, 0.016, 0.017), 0.55)
PLATE = ("plate", (0.03, 0.031, 0.034), 0.35)
HUB = ("hub", (0.012, 0.012, 0.013), 0.25)
KEY = ("key", (0.045, 0.046, 0.05), 0.45)
METAL = ("metal", (0.55, 0.56, 0.57), 0.3)
STEEL = ("steel", (0.28, 0.285, 0.29), 0.35)
MARK = ("centre_mark", (0.5, 0.02, 0.015), 0.35)
HOUSING = ("housing", (0.02, 0.02, 0.022), 0.6)
HOLE = ("hole", (0.004, 0.004, 0.004), 0.8)
WHITE = ("legend_white", (0.82, 0.82, 0.82), 0.5)

RIM_RADIUS, RIM_ACROSS, RIM_DEEP = 12.05, 1.42, 1.6

# Spokes and the wings that carry the buttons, right half from the top.
SPOKES = mirrored([
    (0, 3.7), (1.6, 3.75), (2.6, 4.3), (3.7, 5.0), (5.6, 5.0), (6.8, 4.2), (7.2, 2.9), (7.35, 1.9), (9.2, 1.7),
    (10.9, 1.6), (10.9, -2.2), (9.2, -2.3), (7.4, -2.3), (4.7, -2.45), (3.1, -2.9), (2.0, -4.0), (1.75, -5.8),
    (1.75, -8.0), (1.8, -10.8), (0, -10.9),
])
FACE_HEIGHT = 0.35

PEDALS = {
    # name: (centre x, half width, half height)
    "pedal_clutch": (-9.6, 1.35, 2.1), "pedal_brake": (-5.2, 1.35, 2.1), "pedal_gas": (-0.8, 1.05, 2.6),
}
PEDAL_TOP = -14.9
SHIFTER = (10.0, -18.4)
GEAR_COLUMNS = (-2.85, -0.95, 0.95, 2.85)
GEAR_ROW = 2.35


def rim_field(x, y, z):
    """Leather ring, thicker where the hands hold it, reaching inward to
    wrap the ends of the spokes."""
    radius = np.hypot(x, y)
    height = np.where(radius > 0, y / np.maximum(radius, 0.01), 0)
    hold = np.exp(-(((height - 0.42) / 0.2) ** 2)) * 0.16
    tube = (np.hypot((radius - RIM_RADIUS) / (RIM_ACROSS + hold), z / RIM_DEEP) - 1) * RIM_ACROSS
    sides = intersect(np.abs(y + 0.3) - 2.1, 8.7 - np.abs(x), 0.4)
    below = intersect(np.abs(x) - 1.95, y + 8.7, 0.4)
    wraps = intersect(intersect(np.minimum(sides, below), radius - RIM_RADIUS), np.abs(z) - 0.75, 0.45)
    solid = blend(tube, wraps, 0.8)
    # Seams between the panels of leather.
    for seam in (32, 148, -32, -148, 78, 102):
        turn = math.radians(seam)
        across = np.abs(-x * math.sin(turn) + y * math.cos(turn))
        ahead = x * math.cos(turn) + y * math.sin(turn)
        solid = solid + 0.05 * np.exp(-((across / 0.07) ** 2)) * (ahead > 0)
    return solid


def build_wheel():
    rim = settle(finish(mesh_field(rim_field, (-14, -14, -1.8), (14, 14, 1.8), 0.1, 45_000), "wheel", LEATHER))

    def band(x, y, z):
        radius = np.hypot(x, y)
        tube = (np.hypot((radius - RIM_RADIUS) / RIM_ACROSS, z / RIM_DEEP) - 1) * RIM_ACROSS - 0.05
        return intersect(intersect(tube, np.abs(x) - 0.5, 0.04), -y)

    finish(mesh_field(band, (-0.7, 10, -1.9), (0.7, 14, 1.9), 0.06, 1_500), "centre_mark", MARK, rim)

    def spokes(x, y, z):
        middle = np.hypot(x, y)
        front = FACE_HEIGHT + 0.25 * (1 - smoothstep(3.4, 6, middle))
        solid = intersect(region(SPOKES, x, y), z - front, 0.18)
        return intersect(solid, -0.55 - z, 0.12)

    settle(finish(mesh_field(spokes, (-11.2, -11.2, -0.8), (11.2, 5.4, 0.9), 0.07, 16_000), "spokes", PLATE, rim))
    ring = [(3.3, -0.4), (3.3, 0.35), (3.15, 0.5), (2.35, 0.5), (2.15, 0.3), (0.02, 0.3)]
    finish(lathe(ring, 0, 0, 0.5, 64), "hub", HUB, rim)
    dome = [(1.95 * math.cos(a), 0.3 + 0.45 * math.sin(a)) for a in (math.pi / 2 * s / 10 for s in range(10))]
    finish(lathe([(1.95, 0)] + dome + [(0.02, 0.75)], 0, 0, 0.5, 64), "hub_cap", PLATE, rim)
    for step in range(6):
        a = math.radians(90 + 60 * step)
        x, y = 2.75 * math.cos(a), 2.75 * math.sin(a)
        finish(lathe([(0.26, -0.1), (0.26, 0.1), (0.2, 0.15), (0.13, 0.15), (0.12, 0.05), (0.02, 0.05)], x, y, 1.0, 16),
               f"bolt_{step}", STEEL, rim)


def key(name, left, bottom, right, top, z, rise, radius=0.15, spec=KEY):
    outline = rounded_box(left, bottom, right, top, radius)
    return finish(plate([outline], z - 0.3, z + rise, 0.07), name, spec)


def build_symbols():
    """The four shapes on the face buttons, as printed lines."""
    x, y, step = 5.2, 3.0, 0.92
    size, width = 0.24, 0.055
    triangle = [(size * math.cos(a), size * math.sin(a) - 0.03) for a in np.radians((90, 210, 330))]
    square = [(-0.19, -0.19), (0.19, -0.19), (0.19, 0.19), (-0.19, 0.19)]
    ring = circle(0, 0, 0.21, 20)
    lines = {
        "triangle": ((0, step), strokes(triangle, width, closed=True)),
        "circle": ((step, 0), strokes(ring, width, closed=True)),
        "cross": ((0, -step), strokes([(-0.19, -0.19), (0.19, 0.19)], width) + strokes([(-0.19, 0.19), (0.19, -0.19)], width)),
        "square": ((-step, 0), strokes(square, width, closed=True)),
    }
    for name, ((dx, dy), shapes) in lines.items():
        cap = flat_cap(f"button_{name}", x + dx, y + dy, FACE_HEIGHT, 0.48, 0.3, HUB)
        mark([[(x + dx + u, y + dy + v) for u, v in shape] for shape in shapes], f"legend_button_{name}", WHITE, cap)


def build_wheel_controls():
    x, y = -5.2, 3.0
    finish(lathe([(1.42, -0.1), (1.42, 0.06), (1.36, 0.1), (0.02, 0.1)], x, y, FACE_HEIGHT, 48), "dpad_well", HUB)
    build_cross(x, y, FACE_HEIGHT + 0.1, 1.2, 0.42, KEY, rise=0.4)
    build_symbols()
    for side, name, label in ((-1, "trigger_left", "L2"), (1, "trigger_right", "R2")):
        cx = side * 4.55
        write(label, cx, -0.25, 0.55, 0.36, WHITE, key(name, cx - 0.55, -0.85, cx + 0.55, 0.35, 0.5, 0.35))
    for side, name, label in ((-1, "button_l3", "L3"), (1, "button_r3", "R3")):
        cx = side * 6.6
        write(label, cx, -1.75, 0.55, 0.34, WHITE, key(name, cx - 0.7, -2.15, cx + 0.7, -1.35, 0.35, 0.35))
    # Two pods hang in the gaps beside the lower spoke.
    pod = [(1.65, -0.8), (1.65, 0.2), (1.55, 0.32), (0.02, 0.32)]
    for side, name in ((-1, "pod_left"), (1, "pod_right")):
        finish(lathe(pod, side * 3.75, -4.1, 0, 48), name, PLATE)
    for sign, name, label in ((1, "button_plus", "+"), (-1, "button_minus", "-")):
        def half(x, y, z, sign=sign):
            disc = np.hypot(x + 3.75, y + 4.1) - 1.4
            return intersect(intersect(disc, 0.05 - sign * (y + 4.1), 0.08), np.abs(z - 0.45) - 0.25, 0.08)

        cap = finish(mesh_field(half, (-5.3, -5.7, 0.1), (-2.2, -2.5, 0.8), 0.05, 1_200), name, KEY)
        write(label, -3.75, -4.1 + sign * 0.68, 0.45, 0.45 if sign > 0 else 0.1, WHITE, cap)

    def dial(x, y, z):
        dx, dy = x - 3.75, y + 4.1
        teeth = 0.06 * np.cos(np.arctan2(dy, dx) * 18)
        ring = np.maximum(np.hypot(dx, dy) - 1.5 - teeth, 0.95 - np.hypot(dx, dy))
        return intersect(ring, np.abs(z - 0.55) - 0.4, 0.08)

    finish(mesh_field(dial, (2.1, -5.8, 0), (5.4, -2.4, 1.1), 0.05, 4_000), "dial", HUB)
    press = flat_cap("button_dial", 3.75, -4.1, 0.32, 0.88, 0.5, KEY)
    arrow = strokes([(4.1, -3.85), (4.1, -4.15), (3.5, -4.15)], 0.09) + [[(3.28, -4.15), (3.55, -3.93), (3.55, -4.37)]]
    mark(arrow, "legend_button_dial", WHITE, press)
    for name, label, cy, width in (("button_select", "SELECT", -5.3, 1.25), ("button_start", "START", -6.75, 1.1)):
        write(label, 0, cy, width, 0.27, WHITE, key(name, -0.95, cy - 0.45, 0.95, cy + 0.45, 0.35, 0.3))


def build_paddles():
    """Shift paddles behind the rim, seen in the gaps above the spokes."""
    for side, name in ((-1, "shoulder_left"), (1, "shoulder_right")):
        blade = smooth_curve([(side * x, y) for x, y in (
            (5.0, 2.4), (6.6, 4.4), (7.6, 6.3), (8.5, 6.7), (9.2, 5.6), (9.5, 3.6), (9.3, 1.2), (8.4, -0.4),
            (6.4, -0.8), (5.0, 0.4),
        )])

        def paddle(x, y, z):
            bend = 0.02 * np.maximum(np.abs(x) - 5, 0) ** 2
            return intersect(region(blade, x, y), np.abs(z + 1.9 - bend) - 0.14, 0.09)

        xs = sorted((side * 4.7, side * 9.9))
        settle(finish(mesh_field(paddle, (xs[0], -1.2, -2.3), (xs[1], 7.1, -1.0), 0.07, 2_500), name, STEEL))


def build_base():
    """Motor housing clamped to the desk behind the wheel."""
    outline = mirrored([
        (0, 3.0), (4, 2.9), (6.2, 1.9), (8.4, 0.2), (10.6, -1.6), (11.4, -4), (11.6, -8), (11.2, -10.2), (8, -10.7),
        (0, -10.8),
    ])

    def housing(x, y, z):
        front = -3.6 - 0.12 * np.maximum(y + 4, 0)
        return intersect(intersect(region(outline, x, y), z - front, 0.7), -9.5 - z, 0.8)

    settle(finish(mesh_field(housing, (-12, -11.2, -9.8), (12, 3.4, -3.2), 0.14, 9_000), "housing", HOUSING))
    finish(lathe([(1.9, -4.2), (1.9, -0.4), (0.02, -0.4)], 0, 0, 0, 40), "column", HUB)


def build_pedals():
    left, right = -12.6, 1.9

    def tray(x, y, z):
        box = region(rounded_box(left, -24.2, right, -15.6, 1.0), x, y)
        # A foot rest in front of the pedals, a well behind them.
        front = -4.0 + 1.9 * (1 - smoothstep(-21.2, -20.6, y))
        return intersect(intersect(box, z - front, 0.25), -6 - z, 0.3)

    low, high = (left - 0.2, -24.5, -6.2), (right + 0.2, -15.3, -1.8)
    body = settle(finish(mesh_field(tray, low, high, 0.1, 8_000), "pedal_tray", HOUSING))
    dimples = [
        circle(x + shift, y, 0.24, 16)
        for y, shift in ((-21.9, 0), (-22.7, 0.95), (-23.5, 0)) for x in np.arange(-11.3, 0.2, 1.9)
    ]
    mark(dimples, "foot_rest", HOLE, body)
    for name, (cx, half_width, half_height) in PEDALS.items():
        cy = PEDAL_TOP - half_height
        outline = rounded_box(cx - half_width, cy - half_height, cx + half_width, cy + half_height, 0.45)
        pedal = finish(plate([outline], -1.9, -1.5, 0.1), name, METAL)
        rows = 4 if half_height > 2.3 else 3
        pitch = (2 * half_height - 1.3) / (rows - 1)
        studs = [
            circle(cx + side * half_width * 0.52, cy + (row - (rows - 1) / 2) * pitch + side * 0.12, 0.23, 18)
            for row in range(rows) for side in (-1, 1)
        ]
        mark(studs, f"legend_{name}", HOLE, pedal)
        arm = rounded_box(cx - 0.45, -20.9, cx + 0.45, cy, 0.1)
        finish(plate([arm], -3.4, -2.0, 0.08), f"arm_{name}", STEEL, pedal)


def build_shifter():
    cx, cy = SHIFTER

    def body(x, y, z):
        box = region(rounded_box(cx - 4.8, cy - 4.4, cx + 4.8, cy + 4.0, 1.5), x, y)
        return intersect(intersect(box, z + 2.0, 0.5), -6 - z, 0.4)

    low, high = (cx - 5, cy - 4.6, -6.2), (cx + 5, cy + 4.2, -1.8)
    housing = settle(finish(mesh_field(body, low, high, 0.1, 5_000), "shifter", HOUSING))
    slots = strokes([(cx + GEAR_COLUMNS[0], cy), (cx + GEAR_COLUMNS[-1], cy)], 0.24)
    slots += strokes([(cx + GEAR_COLUMNS[-1], cy), (cx + GEAR_COLUMNS[-1], cy - GEAR_ROW)], 0.24)
    for column in GEAR_COLUMNS[:3]:
        slots += strokes([(cx + column, cy - GEAR_ROW), (cx + column, cy + GEAR_ROW)], 0.24)
    mark(slots, "gate", STEEL, housing)
    for index, label in enumerate(("1", "2", "3", "4", "5", "6", "R")):
        column = 3 if label == "R" else index // 2
        x = cx + GEAR_COLUMNS[column]
        y = cy + (GEAR_ROW if index % 2 == 0 and label != "R" else -GEAR_ROW)
        tile = key(f"gear_{label.lower()}", x - 0.8, y - 0.8, x + 0.8, y + 0.8, -2.0, 0.25, 0.25)
        write(label, x, y, 0.34 if label == "1" else 0.55, 0.8, WHITE, tile)
    boot = [(1.45, -0.2), (1.35, 0.1), (0.85, 0.7), (0.5, 1.2), (0.3, 1.3), (0.02, 1.3)]
    finish(lathe(boot, cx, cy, -2.0, 32), "boot", LEATHER)
    finish(lathe([(0.24, 0), (0.24, 1.6), (0.02, 1.6)], cx, cy, -0.9, 20), "lever", METAL)
    finish(ellipsoid((cx, cy, 1.3), (1.12, 1.12, 1.05)), "knob", LEATHER)


def main():
    start_empty_scene()
    build_wheel()
    build_wheel_controls()
    build_paddles()
    build_base()
    build_pedals()
    build_shifter()
    export(output_path(), root="pad")


main()
