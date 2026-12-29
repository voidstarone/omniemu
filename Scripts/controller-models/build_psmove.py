"""Builds the PlayStation Move motion controller and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_psmove.py \
        -- Sources/OmniEmu/Resources/gun_psmove.usdz

Traced from straight-on photos of the front, the left side and the back, in
the front photo's pixels; `PX` turns them into centimetres. The controller
stands upright with its buttons toward the viewer (+z) and the ball on top.
The logos on the Move and PS buttons are left off.
"""

import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, apply_modifiers, disc, export, finish, join, output_path, start_empty_scene,
)
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance  # noqa: E402
from sonykit import FACE_SYMBOLS, circle, open_curve, print_text, round_button, stroke  # noqa: E402
from tracekit import Trace, box, plate, recenter, settle  # noqa: E402

SHELL = ("shell", (0.035, 0.035, 0.038), 0.42)
GLOSS = ("gloss", (0.012, 0.012, 0.014), 0.12)
CONTROL = ("control", (0.055, 0.055, 0.06), 0.35)
BALL = ("ball", (0.86, 0.86, 0.83), 0.55)
PRINT = ("print", (0.5, 0.5, 0.52), 0.5)

# The controller is 20 cm tall.
PX = Trace((638, 1096), 91)
AXIS = 638

# Half widths of the handle in pixels, from the rim down to the tip.
PROFILE = [
    (0, 618), (180, 618), (188, 626), (198, 652), (207, 700), (209, 740), (205, 800), (197, 850), (190, 900),
    (182, 950), (176, 1000), (166, 1100), (162, 1200), (161, 1300), (163, 1400), (168, 1500), (176, 1620),
    (186, 1740), (189, 1800), (186, 1850), (176, 1900), (154, 1948), (120, 1984), (70, 2003), (0, 2008),
]
# How far the scoop around the trigger cuts into the back, in cm.
SCOOP = [(645, 0), (700, 0.22), (765, 0.52), (847, 0.78), (890, 0.84), (937, 0.7), (990, 0.36), (1030, 0)]
# The trigger from its side: cm behind the axis, pixel height.
TRIGGER = [
    (0.6, 779), (1.3, 779), (1.27, 822), (1.42, 865), (1.86, 890), (2.3, 902), (2.38, 912), (2.1, 960),
    (1.78, 1000), (1.62, 1010), (0.6, 1010),
]

FACE_BUTTONS = {
    "button_square": (524, 840, 2.08), "button_triangle": (757, 838, 2.08),
    "button_cross": (526, 963, 1.95), "button_circle": (755, 965, 1.95),
}
MOVE = (641, 906)
PS = (641, 1190)
SIDE_KEY = 895


def height(y):
    return PX(0, y)[1]


def upright(profile, segments=64):
    """Turns a (radius in cm, pixel height) profile around the long axis."""
    obj = lathe([(r, height(y)) for r, y in reversed(profile)], 0, 0, 0, segments)
    obj.matrix_world = MODEL_TO_BLENDER @ Matrix.Rotation(-np.pi / 2, 4, "X")
    return obj


def pill(across, along, half_length, radius):
    """Distance to an upright round-ended slot around the origin."""
    return np.hypot(across, np.maximum(np.abs(along) - half_length + radius, 0)) - radius


def interpolate(table, y):
    heights, values = zip(*[(height(pixel), value) for pixel, value in reversed(open_curve(table, 8))])
    return np.interp(y, heights, values)


def well(center, half_width, half_height, floor, depth):
    """An upright slot's bottom at height `floor`, leaning with the front of
    the handle; it cuts a recess and lines it."""
    slot = plate([box(0, 0, half_width, half_height, half_width - 0.001)], depth, depth, 0.004)
    lean = np.radians(8 if half_height > half_width else 0)
    move = Matrix.Translation(Vector((*PX(*center), floor))) @ Matrix.Rotation(lean, 4, "X")
    slot.matrix_world = MODEL_TO_BLENDER @ move @ MODEL_TO_BLENDER.inverted() @ slot.matrix_world
    return slot


def carve(obj, cutter):
    """Cuts one solid out of another."""
    modifier = obj.modifiers.new("carve", "BOOLEAN")
    modifier.operation = "DIFFERENCE"
    modifier.solver = "EXACT"
    modifier.object = cutter
    apply_modifiers(obj)
    bpy.data.objects.remove(cutter)


def build_body():
    edge = [(PX.length(r), height(y)) for r, y in open_curve(PROFILE[1:-1], 5)]
    # Both halves, so that the axis is no wall.
    outline = np.array([*edge, (0, height(2008)), *[(-r, y) for r, y in reversed(edge)]])
    radii = np.array(sorted((y, r) for r, y in edge))

    def surface(y):
        return np.interp(y, radii[:, 0], radii[:, 1])

    def solid(x, y, z):
        shell = polygon_distance(outline, np.hypot(x, z), y)
        # The scoop curves round toward both sides.
        depth = interpolate(SCOOP, y)
        floor = np.where(depth > 0.002, depth + 0.13 * x * x * np.clip(depth / 0.3, 0, 1), -1)
        shell = intersect(shell, floor - surface(y) - z, 0.1)
        return shell

    top, bottom = height(610), height(2016)
    body = mesh_field(solid, (-2.4, bottom, -2.4), (2.4, top, 2.4), 0.06, 34_000)
    carve(body, well(MOVE, 0.84, 1.38, 1.78, 1.0))
    carve(body, well(PS, 0.62, 0.62, 1.6, 1.0))
    settle(finish(body, "body", SHELL))
    finish(recenter(well(MOVE, 0.84, 1.38, 1.7, 0.1)), "move_well", GLOSS)
    build_seams(edge, surface)


def build_seams(edge, surface):
    """Dark lines for the strips down the sides and the cap at the foot."""
    foot = height(1818)
    lines = []
    for side in (-1, 1):
        strip = [(r, y) for r, y in edge if y > foot]
        band = [(side * (r + 0.001), y) for r, y in strip] + [(side * (r - 0.12), y) for r, y in reversed(strip)]
        for z in (-0.17, 0.17):
            lines.append(plate([band], z + 0.0125, 0.025))
    radius = float(surface(foot)) + 0.006
    lines.append(disc(0, foot, 0, radius, 0.03, 0.004, normal=Vector((0, 1, 0)), segments=96))
    finish(join(lines), "seams", GLOSS)


def build_ball():
    center, radius = 388, PX.length(204)
    dome = [
        (radius * np.cos(a), center - PX.scale * radius * np.sin(a)) for a in np.radians(np.linspace(89.5, -62, 34))
    ]
    neck = [(0.98, 574), (0.93, 580), (0.92, 592)]
    finish(recenter(upright([*dome, *neck], 56)), "sphere", BALL)
    finish(recenter(upright([
        (0.95, 586), (1.0, 590), (1.08, 599), (1.5, 603), (1.93, 611), (2.0, 615), (2.02, 621), (1.6, 621.5),
    ])), "collar", GLOSS)


def build_front_keys():
    def move(x, y, z):
        dx, dy = x - PX(MOVE[0], 0)[0], y - height(MOVE[1])
        top = 2.12 - 0.05 * dy - 0.12 * dx * dx
        return intersect(intersect(pill(dx, dy, 1.03, 0.54), z - top, 0.08), 1.6 - z)

    x, y = PX(*MOVE)
    key = mesh_field(move, (x - 0.65, y - 1.15, 1.5), (x + 0.65, y + 1.15, 2.3), 0.04, 2_400)
    finish(recenter(key), "button_move", CONTROL)
    symbol, line = 0.115, 0.035
    shapes = {
        "button_triangle": [[(0, 1.2 * symbol), (1.2 * symbol, -0.85 * symbol), (-1.2 * symbol, -0.85 * symbol)]],
        "button_circle": [circle(1.15 * symbol, 28)],
        "button_square": [[(symbol, symbol), (-symbol, symbol), (-symbol, -symbol), (symbol, -symbol)]],
        "button_cross": [[(-symbol, -symbol), (symbol, symbol)], [(-symbol, symbol), (symbol, -symbol)]],
    }
    for name, (px, py, top) in FACE_BUTTONS.items():
        x, y = PX(px, py)
        cap = round_button(name, x, y, top - 0.55, 0.3, 0.55, CONTROL, edge=0.05)
        _, _, ink, color = FACE_SYMBOLS[name]
        for index, points in enumerate(shapes[name]):
            mark = stroke(points, line, x, y, top, closed=len(points) > 2)
            finish(mark, f"legend_{name}_{index}", (ink, color, 0.4), cap)
    x, y = PX(*PS)
    round_button("ps_button", x, y, 1.4, 0.47, 0.34, CONTROL, edge=0.06)


def build_side_keys():
    for name, side in (("button_select", -1), ("button_start", 1)):
        def solid(x, y, z, side=side):
            key = pill(z, y - height(SIDE_KEY), 0.78, 0.29)
            return intersect(intersect(key, x * side - 2.17, 0.07), 1.7 - x * side)

        low, high = sorted((side * 1.6, side * 2.3))
        y = height(SIDE_KEY)
        key = mesh_field(solid, (low, y - 0.9, -0.4), (high, y + 0.9, 0.4), 0.035, 1_600)
        cap = finish(recenter(key), name, CONTROL)
        text = name.split("_")[1].upper()
        # The word reads from the top down, as on the controller.
        print_text(text, f"legend_{name}", side * 2.17, y, 0, 0.32, PRINT, cap, right=(0, -1, 0), up=(0, 0, 1) if side < 0 else (0, 0, -1))


def build_trigger():
    outline = np.array([(-back, height(y)) for back, y in TRIGGER])

    def solid(x, y, z):
        side = polygon_distance(outline, z, y)
        # The hook is a little wider than the neck above it.
        half = 0.72 + 0.2 * np.clip((height(830) - y) / 0.8, 0, 1)
        return intersect(side, np.abs(x) - half, 0.13)

    low, high = outline.min(axis=0) - 0.1, outline.max(axis=0) + 0.1
    trigger = finish(recenter(mesh_field(
        solid, (-1.1, low[1], low[0]), (1.1, high[1], high[0]), 0.045, 5_000,
    )), "trigger", CONTROL)
    up = Vector((0, 0.86, -0.5))
    print_text("T", "legend_trigger", 0, height(955), -2.125, 0.5, PRINT, trigger, right=(-1, 0, 0), up=up)


def build_details():
    holes = []
    for x, y, z in ((-1.72, 692, -1.42), (1.72, 692, -1.42), (-1.3, 1765, -1.55), (1.3, 1765, -1.55)):
        holes.append(disc(x, height(y), z, 0.24, 0.12, 0.03, normal=Vector((x, 0, z)).normalized(), segments=24))
    finish(join(holes), "screw_holes", GLOSS)


def main():
    start_empty_scene()
    build_body()
    build_ball()
    build_front_keys()
    build_side_keys()
    build_trigger()
    build_details()
    export(output_path(), root="gun")


main()
