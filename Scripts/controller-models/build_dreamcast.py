"""Builds the Sega Dreamcast controller and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_dreamcast.py \
        -- Sources/OmniEmu/Resources/pad_dreamcast.usdz

The face is traced from a near straight-on photo; the deep back with its
memory unit bay and hanging triggers follows a photo of the top edge. A
memory unit is fitted, so its screen shows in the window. Logos are left off.
Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, join, output_path, slab, start_empty_scene  # noqa: E402
from nintendokit import arc, blend, cross, plate, screw_holes  # noqa: E402
from partskit import build_cross, lathe  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract,
)
from segakit import build_halves, flat_cap, inside, mirrored, write  # noqa: E402
from tracekit import Trace, box, recenter, region, rounded  # noqa: E402

SHELL = ("shell", (0.72, 0.72, 0.7), 0.5)
GREY = ("grey", (0.42, 0.42, 0.41), 0.5)
STICK = ("stick_grey", (0.4, 0.4, 0.39), 0.6)
SCREEN = ("screen", (0.05, 0.16, 0.125), 0.2)
BEZEL = ("bezel", (0.6, 0.62, 0.56), 0.4)
CORD = ("cord", (0.33, 0.33, 0.42), 0.5)
MOULDED = ("legend_moulded", (0.45, 0.45, 0.44), 0.6)
HOLE = ("hole", (0.03, 0.03, 0.03), 0.8)
# Cap and the deeper tone of the letter moulded into it.
FACE_COLORS = {
    "a": (("cap_red", (0.75, 0.05, 0.045), 0.35), ("legend_red", (0.38, 0.012, 0.012), 0.5)),
    "b": (("cap_blue", (0.03, 0.17, 0.62), 0.35), ("legend_blue", (0.01, 0.055, 0.28), 0.5)),
    "x": (("cap_yellow", (0.88, 0.62, 0.01), 0.35), ("legend_yellow", (0.45, 0.28, 0.004), 0.5)),
    "y": (("cap_green", (0.08, 0.48, 0.2), 0.35), ("legend_green", (0.02, 0.2, 0.08), 0.5)),
}

# The controller is about 14.6 cm wide and spans 845 pixels.
px = Trace((648, 440), 57.9)

OUTLINE = mirrored(px.outline([(648 + dx, y) for dx, y in (
    (0, 25), (70, 29), (147, 50), (200, 88), (243, 134), (262, 142), (305, 148), (350, 158), (374, 186),
    (392, 250), (411, 340), (421, 440), (423, 530), (417, 620), (401, 705), (376, 785), (346, 848),
    (322, 892), (306, 911), (292, 903), (281, 868), (273, 822), (264, 783), (242, 760), (170, 743),
    (90, 735), (0, 733),
)]), 6)
HOOD_HALF = px.length(149)
HOOD_BEND = px(648, 299)
HOOD = [(HOOD_HALF, 8.0), (-HOOD_HALF, 8.0)] + arc(0, HOOD_BEND[1], HOOD_HALF, 180, 360, 40)
WINDOW = rounded(px.outline([(537, 160), (590, 147), (706, 147), (759, 160), (756, 345), (540, 345)]), 0.3)
SCREEN_AT = px(648, 252)
DISC, DISC_RADIUS = px(648, 330), px.length(322)
THUMB = px(322, 288)
COLLAR_RADIUS, SOCKET_RADIUS = px.length(88), px.length(61)
DPAD, DPAD_REACH, DPAD_HALF = px(379, 478), px.length(71), px.length(26)
BUTTONS = {"y": px(936, 270), "x": px(859, 343), "b": px(1019, 343), "a": px(943, 415)}
BUTTON_RADIUS = px.length(34)
START = smooth_curve(px.outline([
    (648, 594), (655, 600), (674, 634), (692, 664), (688, 673), (648, 677), (608, 673), (604, 664),
    (622, 634), (641, 600),
]), 5)
# Where the handles fold away from the middle of the face.
CREASE_TOP, CREASE_BOTTOM = (px.length(182), px(0, 594)[1]), (px.length(262), px(0, 775)[1])

# Trigger seen from the side as (z, y).
TRIGGER = smooth_curve([
    (-1.0, 3.55), (-1.7, 3.85), (-2.4, 3.8), (-3.1, 3.55), (-3.75, 3.35), (-4.15, 3.0), (-4.05, 2.5),
    (-3.4, 1.9), (-2.4, 1.4), (-1.0, 1.3),
])
TRIGGER_X = 4.95


def crease_side(x, y):
    """Distance outside the crease line, positive on the handles."""
    (ax, ay), (bx, by) = CREASE_TOP, CREASE_BOTTOM
    length = math.hypot(bx - ax, by - ay)
    return ((np.abs(x) - ax) * (ay - by) + (y - ay) * (bx - ax)) / length


def front_height(x, y):
    droop = np.clip(-y / 8, 0, 1) ** 2.2
    height = 1.35 - 0.011 * x * x - 1.6 * droop - 0.02 * np.maximum(y - 3, 0) ** 2
    # The disc in the middle stands a little above the shoulders and handles.
    ring = np.hypot(x - DISC[0], y - DISC[1])
    height = height - 0.07 * smoothstep(DISC_RADIUS - 0.05, DISC_RADIUS + 0.1, ring)
    height = height - 0.09 * np.clip(1 - np.abs(ring - DISC_RADIUS) / 0.08, 0, 1)
    fold = np.clip(np.minimum(crease_side(x, y), ring - DISC_RADIUS), 0, 3)
    return height - 0.16 * fold


def collar(x, y, z):
    """Cone around the thumbstick, reaching past the edge of the face."""
    ring = np.hypot(x - THUMB[0], y - THUMB[1])
    flare = COLLAR_RADIUS - 0.55 * np.clip(z - 0.95, 0, 1) ** 1.3
    return intersect(intersect(ring - flare, z - 1.62, 0.12), 0.1 - z, 0.4)


def back_height(x, y):
    """Thin wings that thicken into the handles below the triggers."""
    axis = 5.45 - 0.05 * (y + 3)
    ridge = np.exp(-(((np.abs(x) - axis) / 1.75) ** 2))
    along = smoothstep(1.7, 0.2, y) * (1 - 0.75 * smoothstep(-1.0, -7.5, y))
    return -1.15 - 2.1 * ridge * along


def bay(x, y, z):
    """The deep box behind the window, chamfered and shallower downward."""
    outline = region(OUTLINE, x, y)
    sides = np.maximum(np.abs(x) - 3.0, (np.abs(x) - z * 0.7 - 5.6) * 0.82)
    depth = -4.3 + 2.6 * smoothstep(1.0, -5.0, y)
    # Drawn in from the lower edge, so it stays hidden from the front.
    outline = outline + 0.3 * smoothstep(1.0, -3.0, y)
    box_field = intersect(np.maximum(sides, outline), depth - z, 0.35)
    return intersect(box_field, z + 0.4 * smoothstep(1.0, -3.0, y))


def parting(x, y):
    return np.full(np.broadcast(x, y).shape, -0.45) - 1.1 * np.clip((-y - 2.5) / 5.5, 0, 1) ** 1.4


def trigger(x, y, z):
    profile = polygon_distance(TRIGGER, *np.broadcast_arrays(z, y))
    return intersect(profile, np.abs(np.abs(x) - TRIGGER_X) - 0.85, 0.35)


def shell(x, y, z):
    outline = region(OUTLINE, x, y)
    solid = intersect(outline, z - front_height(x, y), 0.5)
    solid = intersect(solid, back_height(x, y) - z, 0.6)
    solid = blend(solid, bay(x, y, z), 0.3)
    solid = np.minimum(solid, collar(x, y, z))
    # Memory unit slot in the top edge, and the window over its screen.
    slot = intersect(np.abs(x) - 2.35, np.abs(z + 1.9) - 1.75, 0.2)
    solid = subtract(solid, np.maximum(slot, 6.0 - y), 0.05)
    hollow = region(WINDOW, x, y) + 0.35 * np.clip(front_height(x, y) - z, 0, 0.8)
    solid = subtract(solid, np.maximum(hollow, 0.5 - z), 0.06)
    # Holes for the controls.
    wells = np.hypot(x - THUMB[0], y - THUMB[1]) - SOCKET_RADIUS
    for bx, by in BUTTONS.values():
        wells = np.minimum(wells, np.hypot(x - bx, y - by) - BUTTON_RADIUS - 0.05)
    wells = np.minimum(wells, region(cross(*DPAD, DPAD_REACH + 0.09, DPAD_HALF + 0.08, 0.1), x, y))
    wells = np.minimum(wells, region(START, x, y) - 0.05)
    solid = subtract(solid, np.maximum(wells, 0.2 - z), 0.04)
    return subtract(solid, trigger(x, y, z) - 0.08, 0.1)


def seat(x, y):
    """Height of the face under a control."""
    return front_height(*np.reshape((x, y), (2, 1, 1, 1))).item()


def build_window():
    x, y = SCREEN_AT
    finish(slab(x, y, 0.48, (3.7, 3.7, 0.1), 0.01), "vmu_bezel", BEZEL)
    finish(plate([box(x, y, 1.6, 1.42, 0.08)], 0.45, 0.56, 0.01), "vmu_screen", SCREEN)
    # The memory unit's end, seen in the slot in the top edge.
    finish(slab(0, 5.7, -1.2, (4.5, 1.0, 1.7), 0.15), "vmu_end", SHELL)


def build_stick():
    x, y = THUMB
    finish(disc(x, y, 0.3, SOCKET_RADIUS + 0.05, 0.1, 0.01), "stick_floor", HOLE)
    dome = [(0.95, 0.2), (0.9, 0.75), (0.75, 1.0), (0.5, 1.12), (0.02, 1.16)]
    finish(lathe(dome, x, y, 0.2), "stick_ball", GREY)
    rim = 0.9
    cap = [(0.45, 0.6), (0.6, 1.3), (rim - 0.05, 1.5), (rim, 1.58), (rim, 1.7), (rim - 0.06, 1.8)]
    cap += [((rim - 0.06) * s, 1.8 + 0.2 * (1 - s * s)) for s in (0.8, 0.5, 0.02)]
    dot = [(0.035, -0.02), (0.035, 0.012), (0.018, 0.022)]
    pieces = [lathe(dot, x + r * math.cos(a), y + r * math.sin(a), 2.0 + 0.2 * (1 - (r / 0.84) ** 2), 8)
              for r, count in ((0.18, 5), (0.36, 10), (0.54, 15), (0.71, 20))
              for a in (2 * math.pi * n / count for n in range(count))]
    pieces.append(lathe(cap, x, y, 0.2))
    finish(join(pieces), "stick", STICK)


def build_triggers():
    for side, suffix in ((-1, "left"), (1, "right")):
        middle = side * TRIGGER_X
        low, high = (middle - 1, 1.0, -4.4), (middle + 1, 4.1, -0.8)
        part = mesh_field(lambda x, y, z: np.maximum(trigger(x, y, z), z + 0.95), low, high, 0.05, 2_500)
        finish(recenter(part), f"trigger_{suffix}", GREY)


def build_start():
    x, y = px(648, 645)
    top = seat(x, y) + 0.17
    finish(plate([START], top - 0.6, top, 0.07), "button_start", GREY)


def build_cord():
    down = Vector((0, -1, 0))
    x, y = px(655, 735)
    pieces = [disc(x, y + 0.2 - 0.33 * n, -0.7, 0.47 - 0.02 * n, 0.24, 0.04, down, 24) for n in range(5)]
    pieces.append(disc(x, y - 0.9, -0.7, 0.3, 2.2, 0.03, down, 24))
    finish(join(pieces), "cable", CORD)


def main():
    start_empty_scene()
    panels = {"hood": (inside(HOOD), GREY, (-2.8, -0.4, 2.8, 7.4))}
    low, high = (-7.6, -8.4, -4.6), (7.6, 7.4, 1.9)
    body = build_halves(shell, parting, panels, SHELL, SHELL, low, high, budget=(18_000, 8_000, 4_500))
    build_window()
    build_stick()
    build_cross(*DPAD, seat(*DPAD) - 0.05, DPAD_REACH, DPAD_HALF, GREY, rise=0.42)
    for letter, (x, y) in BUTTONS.items():
        color, ink = FACE_COLORS[letter]
        cap = flat_cap(f"button_{letter}", x, y, seat(x, y), BUTTON_RADIUS, 0.24, color, hollow=-0.05)
        write(letter.upper(), x, y, 0.42, 0.52, ink, cap)
    build_start()
    write("START", *px(648, 690), 0.95, 0.2, MOULDED, body, name="print_start")
    build_triggers()
    build_cord()
    screw_holes([(-5.6, -3.8), (5.6, -3.8)], 0.22, HOLE, bpy.data.objects["body_back"])
    export(output_path(), root="pad")


main()
