"""Builds Namco's neGcon, the twisting PlayStation pad, and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_negcon.py \
        -- Sources/OmniEmu/Resources/pad_negcon.usdz

Outline and control positions are traced from a photo taken from the front.
The halves are separate parts, since twisting them is a control of its own.
Logos are left off. Units are centimetres.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import blend  # noqa: E402
from sdfkit import intersect, mesh_field, smooth_curve, smoothstep, subtract  # noqa: E402
from segakit import build_cable, flat_cap, mirrored, write  # noqa: E402
from tracekit import Trace, build_disc_pad, region, settle  # noqa: E402

SHELL = ("shell", (0.76, 0.75, 0.71), 0.5)
GREY = ("grey", (0.075, 0.09, 0.105), 0.5)
BLUE = ("blue", (0.018, 0.06, 0.22), 0.4)
RED = ("red", (0.45, 0.008, 0.035), 0.4)
CABLE = ("cable", (0.09, 0.09, 0.095), 0.6)
PRINT = ("print_grey", (0.2, 0.2, 0.2), 0.6)
MOULDED_BLUE = ("legend_blue", (0.008, 0.025, 0.1), 0.5)
MOULDED_RED = ("legend_red", (0.2, 0.003, 0.015), 0.5)

# The pad is about 15.4 cm wide and spans 1080 pixels.
px = Trace((594, 330), 70)

OUTLINE = mirrored(px.outline([
    (594, 107), (700, 107), (850, 105), (985, 107), (1050, 130), (1095, 180), (1115, 260), (1124, 360),
    (1132, 480), (1134, 590), (1118, 645), (1070, 667), (1025, 655), (970, 615), (915, 565), (850, 527),
    (780, 511), (700, 516), (594, 520),
]))
HUB_CENTRE = px(594, 313)[1]
HUB_RADIUS, HUB_REACH = px.length(234), px.length(93)
HUB_DEPTH = 2.15
DPAD, DPAD_RADIUS = px(243, 285), px.length(105)
START = px(371, 403)
BUTTONS = {
    "a": (px(1011, 278), BLUE, MOULDED_BLUE), "b": (px(918, 193), BLUE, MOULDED_BLUE),
    "i": (px(921, 368), RED, MOULDED_RED), "ii": (px(829, 280), RED, MOULDED_RED),
}
BUTTON_RADIUS = px.length(36)
# The red analog buttons travel far, in an oval hollow.
HOLLOW = smooth_curve(px.outline([
    (772, 232), (815, 212), (875, 235), (940, 290), (990, 355), (1002, 415), (975, 458), (915, 458),
    (840, 410), (785, 330),
]))
GAP = 0.06
FACE, BACK = 1.2, -1.35


def front_height(x, y):
    legs = np.clip((-y - 1.2) / 4, 0, 1) ** 2
    hollow = smoothstep(0, 0.6, -region(HOLLOW, x, y))
    return FACE - 0.004 * x * x - 0.45 * legs - 0.35 * hollow


def shell(x, y, z):
    solid = intersect(region(OUTLINE, x, y), z - front_height(x, y), 0.6)
    solid = intersect(solid, BACK - z, 0.6)
    ring = np.hypot((y - HUB_CENTRE) / HUB_RADIUS, z / HUB_DEPTH) - 1
    hub = intersect(ring * HUB_DEPTH, np.abs(x) - HUB_REACH, 0.18)
    solid = blend(solid, hub, 0.45)
    wells = np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.05
    for bx, by in [START] + [place for place, _, _ in BUTTONS.values()]:
        wells = np.minimum(wells, np.hypot(x - bx, y - by) - BUTTON_RADIUS - 0.04)
    return subtract(solid, np.maximum(wells, 0.5 - z), 0.04)


def build_grip(side, name):
    """One half, cut off where the other turns against it."""

    def half(x, y, z):
        return intersect(shell(x, y, z), GAP - side * x, 0.05)

    reach = sorted((side * 0.02, side * 8))
    low, high = (reach[0], -5.1, -2.4), (reach[1], 3.9, 2.4)
    return settle(finish(mesh_field(half, low, high, 0.06, 22_000), name, SHELL))


def build_shoulder(side, name):
    """Bar along the top corner, a little proud of the shell."""
    corners = px.outline([(812, 66), (930, 68), (1010, 86), (1073, 128), (1075, 220), (1000, 220), (812, 220)])
    outline = [(side * x, y) for x, y in corners]

    def bar(x, y, z):
        return intersect(region(outline, x, y), np.abs(z + 0.1) - 0.72, 0.14)

    xs = [x for x, _ in outline]
    low, high = (min(xs) - 0.1, 1.5, -1), (max(xs) + 0.1, 4, 0.9)
    finish(mesh_field(bar, low, high, 0.05, 2_500), name, GREY)


def main():
    start_empty_scene()
    left = build_grip(-1, "grip_left")
    build_grip(1, "grip_right")
    build_shoulder(-1, "shoulder_left")
    build_shoulder(1, "shoulder_right")
    build_disc_pad(*DPAD, 0.75, DPAD_RADIUS, px.length(30), GREY, rise=0.6, relief=0.17)
    flat_cap("button_start", *START, 0.75, BUTTON_RADIUS, 0.6, GREY)
    write("START", *px(379, 351), 0.98, 0.25, PRINT, left, name="print_start")
    for name, (place, cap_spec, legend_spec) in BUTTONS.items():
        rise = 0.75 if cap_spec == RED else 0.62
        cap = flat_cap(f"button_{name}", *place, 0.75, BUTTON_RADIUS, rise, cap_spec, depth=0.4)
        width = {"i": 0.1, "ii": 0.26}.get(name, 0.32)
        write(name.upper(), *place, width, 0.34, legend_spec, cap)
    build_cable(px(449, 0)[0], px(0, 107)[1], 0, CABLE)
    export(output_path(), root="pad")


main()
