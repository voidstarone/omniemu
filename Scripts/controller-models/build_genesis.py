"""Builds the original three-button Sega Genesis pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_genesis.py \
        -- Sources/OmniEmu/Resources/pad_genesis.usdz

Outline and control positions are traced from a straight-on photo of the
Mega Drive pad, which shares the mould; colours and printing are those of the
US Genesis pad. Logos are left off. Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, output_path, start_empty_scene  # noqa: E402
from nintendokit import circle, screw_holes  # noqa: E402
from sdfkit import intersect, smooth_curve, smoothstep, subtract  # noqa: E402
from segakit import (  # noqa: E402
    bounds_of, build_cable, build_halves, capsule, capsule_button, circle_region, flat_cap, inside, mark,
    mirrored, triangle, write,
)
from tracekit import Trace, build_disc_pad, region  # noqa: E402

SHELL = ("shell", (0.036, 0.037, 0.039), 0.6)
SHELL_BACK = ("shell_back", (0.02, 0.021, 0.023), 0.5)
GLOSS = ("gloss", (0.008, 0.008, 0.009), 0.14)
RUBBER = ("rubber", (0.022, 0.022, 0.024), 0.5)
CAP = ("cap", (0.018, 0.018, 0.02), 0.3)
START = ("start_grey", (0.5, 0.5, 0.47), 0.4)
WHITE = ("legend_white", (0.85, 0.85, 0.85), 0.5)
MOULDED = ("legend_moulded", (0.22, 0.22, 0.23), 0.5)
HOLE = ("hole", (0.004, 0.004, 0.004), 0.8)

# The pad is about 15.6 cm wide and spans 1667 pixels.
px = Trace((963, 740), 106.9)

OUTLINE = mirrored(px.outline([
    (963, 285), (1100, 295), (1250, 325), (1400, 375), (1550, 445), (1650, 512), (1730, 594),
    (1778, 680), (1797, 775), (1785, 875), (1745, 980), (1690, 1075), (1610, 1168), (1545, 1225),
    (1480, 1252), (1420, 1248), (1365, 1212), (1333, 1160), (1298, 1110), (1240, 1065), (1150, 1025),
    (1060, 1003), (963, 997),
]))
BUTTON_PANEL = smooth_curve(px.outline([
    (1108, 850), (1140, 758), (1220, 685), (1340, 605), (1480, 553), (1590, 540), (1685, 577),
    (1732, 655), (1728, 740), (1672, 812), (1560, 862), (1450, 910), (1350, 970), (1265, 996),
    (1180, 985), (1125, 930),
]))
DPAD, RING_RADIUS, DPAD_RADIUS = px(495, 760), px.length(262), px.length(156)
BUTTONS = {"a": px(1253, 855), "b": px(1420, 765), "c": px(1603, 695)}
BUTTON_RADIUS = px.length(81)
ROW_TURN = math.radians(24)
SCREWS = [(395, 575), (1532, 575), (963, 505), (963, 900), (410, 1120), (1516, 1120)]
START_AT, START_TURN = px(1310, 522), math.radians(25.5)
START_WELL = (px.length(100), px.length(40))

# Back of the shell: thick palm pads around a shallow middle.
PALM, MIDDLE = -1.5, -0.95


def front_height(x, y):
    lobes = np.clip((-y - 0.5) / 4.5, 0, 1) ** 2
    height = 1.15 - 0.007 * x * x - 0.45 * lobes
    ring = np.hypot(x - DPAD[0], y - DPAD[1])
    height = height - 0.3 * (1 - smoothstep(DPAD_RADIUS, RING_RADIUS, ring))
    bowl = -region(BUTTON_PANEL, x, y)
    return height - 0.14 * smoothstep(0, 0.55, bowl)


def back_height(x, y):
    """The step between the palm pads and the middle is an arch."""
    arch = np.hypot(x / 3.35, np.maximum(y + 1.2, 0) / 2.5) - 1
    return MIDDLE + (PALM - MIDDLE) * smoothstep(-0.02, 0.17, arch)


def parting(x, y):
    return np.full(np.broadcast(x, y).shape, -0.35)


def shell(x, y, z):
    outline = region(OUTLINE, x, y)
    solid = intersect(outline, z - front_height(x, y), 0.8)
    solid = intersect(solid, back_height(x, y) - z, 0.4)
    wells = np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.06
    for bx, by in BUTTONS.values():
        wells = np.minimum(wells, np.hypot(x - bx, y - by) - BUTTON_RADIUS - 0.05)
    wells = np.minimum(wells, capsule(x, y, *START_AT, *START_WELL, START_TURN))
    return subtract(solid, np.maximum(wells, 0.62 - z), 0.05)


def build_ring_marks(ring):
    """White arrows and dots around the d-pad."""
    distance = px.length(235)
    for turn in range(0, 360, 90):
        a = math.radians(turn)
        x, y = DPAD[0] + distance * math.cos(a), DPAD[1] + distance * math.sin(a)
        mark([triangle(x, y, 0.3, turn)], "ring_arrow", WHITE, ring)
        a += math.pi / 4
        x, y = DPAD[0] + distance * math.cos(a), DPAD[1] + distance * math.sin(a)
        mark([circle(x, y, 0.06, 16)], "ring_dot", WHITE, ring)


def main():
    start_empty_scene()
    panels = {
        "panel_dpad": (circle_region(*DPAD, RING_RADIUS), GLOSS, bounds_of(circle(*DPAD, RING_RADIUS))),
        "panel_buttons": (inside(BUTTON_PANEL), GLOSS, bounds_of(BUTTON_PANEL)),
    }
    body = build_halves(shell, parting, panels, SHELL, SHELL_BACK, (-8, -5.1, -1.7), (8, 4.5, 1.4))
    ring, panel = (bpy.data.objects[name] for name in panels)
    build_ring_marks(ring)
    build_disc_pad(*DPAD, 0.72, DPAD_RADIUS - 0.02, px.length(40), RUBBER, rise=0.5, relief=0.24)
    for letter, (x, y) in BUTTONS.items():
        cap = flat_cap(f"button_{letter}", x, y, 0.62, BUTTON_RADIUS, 0.55, CAP)
        write(letter.upper(), x, y, 0.52, 0.32, MOULDED, cap, ROW_TURN)
        ax, ay = x - 0.42, y + 0.97
        write(letter.upper(), ax, ay, 0.34, 0.2, WHITE, panel, ROW_TURN, name=f"print_{letter}", onto=[panel, body])
    capsule_button("button_start", *START_AT, 0.62, px.length(82), px.length(23), 0.52, START_TURN, START)
    write("START", *px(1276, 452), 0.95, 0.19, WHITE, body, START_TURN, name="print_start")
    write("TRIGGER", *px(1490, 945), 1.25, 0.19, WHITE, body, ROW_TURN, name="print_trigger")
    build_cable(px(960, 0)[0], px(0, 285)[1], 0, RUBBER)
    screw_holes([px(x, y) for x, y in SCREWS], 0.28, HOLE, bpy.data.objects["body_back"])
    export(output_path(), root="pad")


main()
