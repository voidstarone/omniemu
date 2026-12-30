"""Builds the arcade steering wheel, pedals and shifter as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_wheel.py \
        -- Sources/OmniEmu/Resources/pad_arcade_wheel.usdz

Traced from the control panel drawings in the manual of the OutRun 2 deluxe
cabinet (front view, and the view from above for depths); colours are from the
photo of the cabinet in the same manual. The badge on the hub is left blank.
The eight numbered buttons sit on the panel that is empty on the cabinet: other
games have view buttons there. The shifter's two ways are buttons 5 and 6.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cabinetkit import (  # noqa: E402
    BLACK, HOLE, RUBBER, STEEL, WHITE, block, named_button, numbered_button, pedal, tube,
)
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import plate, rounded_box, strokes  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, smoothstep  # noqa: E402
from segakit import mark, mirrored, triangle  # noqa: E402
from tracekit import Trace, region, rounded, settle  # noqa: E402

DASH = ("dash", (0.03, 0.031, 0.034), 0.6)
LEATHER = ("leather", (0.016, 0.016, 0.017), 0.55)
SPOKE = ("spoke", (0.055, 0.056, 0.06), 0.35)
BADGE = ("badge", (0.9, 0.62, 0.02), 0.35)
DIAL = ("dial", (0.78, 0.76, 0.68), 0.5)
NEEDLE = ("needle", (0.75, 0.03, 0.02), 0.4)

# The front view: the wheel's middle, and its 128 pixel radius as 13.5 cm.
TRACE = Trace((487, 731), 9.48)
RIM_RADIUS, RIM_ACROSS = 12.24, 1.27
DASH_FRONT, DASH_BACK = -8.0, -15.0
SHIFTER_FRONT = -1.0

SPOKES = mirrored([
    (x / 9.48, y / 9.48) for x, y in (
        (0, 44), (30, 42), (58, 32), (80, 20), (108, 14), (108, -26), (88, -22), (62, -21), (45, -38), (24, -66),
        (18, -84), (19, -110), (0, -110),
    )
])
# (centre x, centre y, radius) in pixels.
GAUGES = ((365, 672, 17), (432, 695, 21), (487, 672, 24), (546, 692, 26), (627, 672, 18))


def build_wheel():
    def rim(x, y, z):
        radius = np.hypot(x, y)
        solid = np.hypot(radius - RIM_RADIUS, z / 1.1) - RIM_ACROSS
        for seam in (53, 127, 200, 340):
            turn = math.radians(seam)
            across = np.abs(-x * math.sin(turn) + y * math.cos(turn))
            ahead = x * math.cos(turn) + y * math.sin(turn)
            solid = solid + 0.06 * np.exp(-((across / 0.09) ** 2)) * (ahead > 0)
        return solid

    wheel = settle(finish(mesh_field(rim, (-14, -14, -1.6), (14, 14, 1.6), 0.11, 30_000), "wheel", LEATHER))

    def spokes(x, y, z):
        # Dished: the hub lies behind the rim.
        front = -1.0 + 0.9 * smoothstep(4, 11, np.hypot(x, y))
        return intersect(intersect(region(SPOKES, x, y), z - front, 0.2), front - 0.8 - z, 0.15)

    settle(finish(mesh_field(spokes, (-12, -12, -2.2), (12, 5, 0.4), 0.09, 14_000), "spokes", SPOKE, wheel))
    ring = [(3.5, -1), (3.5, 0.25), (3.35, 0.4), (2.0, 0.4), (1.9, 0.25), (0.02, 0.25)]
    finish(lathe(ring, 0, 0, -1.0, 64), "hub", RUBBER, wheel)
    finish(lathe([(1.75, 0), (1.75, 0.35), (1.6, 0.45), (0.02, 0.5)], 0, 0, -0.8, 48), "badge", BADGE, wheel)
    for step in range(8):
        a = math.radians(22.5 + 45 * step)
        bolt = [(0.3, -0.1), (0.3, 0.1), (0.24, 0.15), (0.14, 0.15), (0.13, 0.05), (0.02, 0.05)]
        finish(lathe(bolt, 2.68 * math.cos(a), 2.68 * math.sin(a), -0.6, 16), f"bolt_{step}", STEEL, wheel)
    tube([(0, 0, -1.5), (0, 0, DASH_BACK)], 1.4, "column", BLACK)


def build_dash():
    outline = rounded(TRACE.outline([
        (178, 797), (814, 797), (814, 662), (775, 640), (640, 632), (560, 618), (415, 618), (340, 632), (217, 640),
        (178, 662),
    ]), 1.2)

    def solid(x, y, z):
        # The hood over the gauges bulges toward the driver, as from above.
        bulge = 2.2 * np.exp(-((x / 11) ** 2)) * smoothstep(-6, 4, y)
        lip = 1.2 * smoothstep(9.6, 10.6, y + 0.0035 * x**2)
        return intersect(intersect(region(outline, x, y), z - DASH_FRONT - bulge - lip, 0.6), DASH_BACK - z, 0.4)

    (left, bottom), (right, top) = np.min(outline, axis=0), np.max(outline, axis=0)
    low, high = (left - 0.3, bottom - 0.3, DASH_BACK - 0.3), (right + 0.3, top + 0.3, -3.5)
    dash = settle(finish(mesh_field(solid, low, high, 0.2, 14_000), "dash", DASH))
    for index, (px, py, radius) in enumerate(GAUGES):
        x, y = TRACE(px, py)
        build_gauge(index, x, y, TRACE.length(radius), dash)
    return dash


def build_gauge(index, x, y, r, dash):
    z = DASH_FRONT + 2.2 * math.exp(-((x / 11) ** 2)) * float(smoothstep(-6, 4, y))
    bezel = [(r + 0.35, -0.8), (r + 0.35, 0.5), (r + 0.2, 0.65), (r, 0.6), (r, 0.35), (0.02, 0.35)]
    finish(lathe(bezel, x, y, z, 40), f"bezel_{index}", BLACK, dash)
    face = finish(lathe([(r - 0.05, 0.3), (r - 0.05, 0.42), (0.02, 0.42)], x, y, z, 40), f"dial_{index}", DIAL, dash)
    ticks = []
    for a in np.radians(np.arange(-40, 221, 26)):
        c, s = math.cos(a), math.sin(a)
        ticks += strokes([(x + 0.72 * r * c, y + 0.72 * r * s), (x + 0.9 * r * c, y + 0.9 * r * s)], 0.1)
    mark(ticks, f"ticks_{index}", HOLE, face)
    mark(strokes([(x, y), (x - 0.55 * r, y - 0.35 * r)], 0.16), f"needle_{index}", NEEDLE, face)


def build_buttons():
    left, top = TRACE(196, 655)
    right, bottom = TRACE(352, 792)
    z = DASH_FRONT + 0.5
    panel = finish(plate([rounded_box(left, bottom, right, top, 0.6)], z - 2, z, 0.1), "button_panel", BLACK)
    for index, number in enumerate((1, 2, 3, 4, 7, 8, 9, 10)):
        x = left + 2.25 + (index % 4) * 4.0
        numbered_button(number, x, top - 2.1 - (index // 4) * 3.9, z, 1.5)
    for name, x in (("start", left + 4.25), ("coin", left + 12.25)):
        named_button(name, x, bottom + 3.4, z, panel, 1.5)


def build_shifter():
    front = SHIFTER_FRONT
    outline = rounded(TRACE.outline([
        (673, 688), (782, 688), (782, 797), (748, 827), (710, 827), (673, 797),
    ]), 0.8)
    box = block("shifter_box", outline, DASH_BACK + 2, front, DASH, 0.6, 0.16, 6_000)
    x, y = TRACE(728, 737)
    gate = finish(plate([rounded_box(x - 3.6, y - 4.4, x + 3.6, y + 4.4, 0.4)], front - 0.2, front + 0.15, 0.06),
                  "gate", STEEL, box)
    mark([rounded_box(x - 0.55, y - 1.7, x + 0.55, y + 1.7, 0.5)], "gate_slot", HOLE, gate)
    for number, side in ((6, 1), (5, -1)):
        cy = y + side * 2.95
        cap = finish(plate([rounded_box(x - 2.9, cy - 1.05, x + 2.9, cy + 1.05, 0.35)], front, front + 0.6, 0.12),
                     f"button_{number}", BLACK)
        mark([triangle(x, cy - side * 0.1, 1.3, 90 * side)], f"legend_button_{number}", WHITE, cap)
    lever = tube([(x, y, front - 1), (x, y, front + 4)], 0.42, "lever", STEEL)
    # A tall knob, wider at the end the hand is on.
    knob = [(0.7, 0), (0.95, 0.4), (1.2, 1.6), (1.55, 3.2), (1.7, 4.3), (1.6, 5.0), (1.15, 5.4), (0.02, 5.5)]
    finish(lathe(knob, x, y, front + 2.2, 40), "knob", LEATHER, lever)


def build_pedals():
    tray = rounded_box(-9.5, -30.5, 9.5, -16.8, 0.8)
    block("pedal_tray", tray, -16, -12.5, DASH, 0.4, 0.16, 4_000)
    block("pedal_post", rounded_box(-6, -18, 6, -5, 0.6), -16, -13, BLACK, 0.4, 0.16, 3_000)
    pedal("pedal_brake", -4.3, -23.3, 2.9, 2.6, -8.0, 3)
    pedal("pedal_gas", 4.3, -23.9, 1.9, 4.1, -8.0, 5)


def main():
    start_empty_scene()
    build_wheel()
    build_dash()
    build_buttons()
    build_shifter()
    build_pedals()
    export(output_path(), root="pad")


main()
