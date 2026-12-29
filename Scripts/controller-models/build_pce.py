"""Builds the TurboGrafx-16 TurboPad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_pce.py \
        -- Sources/OmniEmu/Resources/pad_pce.usdz

Shape and control positions are traced from a straight-on photo of the TurboDuo
pad, which shares the TurboPad's moulding; printing and colours follow photos
of the TurboPad itself. Logos are left off.
"""

import os
import sys

import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from tracekit import (  # noqa: E402
    Trace, arc, bend, box, build_disc_pad, clean, plate, print_on, region, rounded, settle,
)

SHELL = ("shell", (0.022, 0.022, 0.023), 0.6)
PANEL = ("panel", (0.034, 0.036, 0.04), 0.5)
GREY = ("grey", (0.2, 0.2, 0.185), 0.4)
RUBBER = ("rubber", (0.05, 0.051, 0.054), 0.6)
SLIDER = ("slider", (0.24, 0.24, 0.23), 0.4)
TRACK = ("track", (0.075, 0.075, 0.075), 0.5)
WELL = ("well", (0.006, 0.006, 0.007), 0.7)
YELLOW = ("legend_yellow", (0.85, 0.85, 0.03), 0.5)
ORANGE = ("legend_orange", (1.0, 0.14, 0.02), 0.5)
FONT = "/System/Library/Fonts/Supplemental/DIN Condensed Bold.ttf"

# The pad is about 13.5 cm wide and spans 1855 pixels.
px = Trace((960, 550), 137.4)

OUTLINE = rounded(
    px.outline([(33, 977), (33, 203), (712, 125), (1230, 125), (1887, 210), (1887, 977)]),
    [0.35, 0.5, 0, 0, 0.5, 0.35],
)
HOOD_CENTER = px(971, 374)
HOOD_HALF = px.length(259)
HOOD = rounded(
    [(HOOD_CENTER[0] + HOOD_HALF, 3.34), (HOOD_CENTER[0] - HOOD_HALF, 3.34)], 0
) + arc(*HOOD_CENTER, HOOD_HALF, 180, 360, 32)

DPAD, DPAD_RADIUS = px(335, 710), px.length(161)
BUTTONS = {"button_ii": px(1417, 780), "button_i": px(1636, 780)}
SWITCHES = {"button_turbo_ii": px(1417, 456), "button_turbo_i": px(1629, 456)}
CAPSULES = {"button_select": (px(862, 778), "Select"), "button_run": (px(1080, 778), "Run")}
BUTTON_RADIUS = px.length(74)

FACE, BACK = 0.95, -1.05
PARTING = -0.45
PANEL_TOP = FACE + 0.015


def panel_outline():
    """The smooth face plate that wraps the d-pad, the hood and button I."""
    ring_x, ring_y = px(977, 380)
    ring = px.length(338)
    pad_ring = px.length(197)
    return (
        px_bend((205, 335), (205, 300), (240, 300)) + px_bend((595, 300), (627, 300), (634, 335))
        + arc(ring_x, ring_y, ring, 180, 360, 48)
        + px_bend((1316, 345), (1316, 308), (1352, 308)) + px_bend((1700, 308), (1735, 308), (1735, 343))
        + [px(1735, 690)] + arc(*BUTTONS["button_i"], px.length(126), 25, -90, 28)
        + px_bend((470, 910), (436, 910), (440, 876))
        + arc(*DPAD, pad_ring, -52, 118, 40) + px_bend((236, 542), (205, 549), (205, 515))
    )


def px_bend(*pixels):
    return bend(*px.outline(pixels))


def front_height(x, y):
    """Flat face rolling off toward the short sides and the slanted top."""
    return FACE - 0.55 * np.maximum(np.abs(x) - 5.95, 0) ** 1.5 - 0.5 * np.maximum(y - 2.2, 0)


def hood_height(y):
    return FACE + 0.13 + 0.035 * np.maximum(y - HOOD_CENTER[1] + HOOD_HALF, 0) ** 1.5


def body(x, y, z):
    outline = region(OUTLINE, x, y)
    return intersect(intersect(outline, z - front_height(x, y), 0.32), BACK - z, 0.3)


def hood(x, y, z):
    """The raised tongue the cable comes out of."""
    solid = intersect(region(HOOD, x, y), z - hood_height(y), 0.12)
    solid = intersect(solid, BACK + 0.1 - z, 0.12)
    cord = np.hypot(x - HOOD_CENTER[0], z + 0.1) - 0.36
    return subtract(solid, np.maximum(cord, 3.0 - y))


def dpad_well(x, y, z):
    return np.maximum(np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.09, 0.5 - z)


def build_shell():
    low, high = (-7, -3.4, -1.2), (7, 3.6, 1.8)

    def front(x, y, z):
        return intersect(subtract(body(x, y, z), dpad_well(x, y, z), 0.05), PARTING + 0.015 - z, 0.03)

    def back(x, y, z):
        return intersect(body(x, y, z), z - PARTING + 0.015, 0.03)

    shell = settle(finish(clean(mesh_field(front, low, high, 0.05, 14_000)), "body", SHELL))
    finish(clean(mesh_field(back, low, high, 0.07, 5_000)), "body_back", SHELL)
    low, high = (-2.1, -0.8, -1.1), (2.2, 3.5, 1.9)
    settle(finish(clean(mesh_field(hood, low, high, 0.035, 9_000)), "hood", SHELL))
    for index, (x, y) in enumerate(((-6, -2.6), (6, -2.6), (-6, 1.9), (6, 1.9))):
        finish(disc(x, y, BACK, 0.38, 0.24, 0.1), f"foot_{index}", RUBBER)
    return shell


def build_panel():
    holes = [arc(x, y, BUTTON_RADIUS + 0.09, 0, 360, 48)[:-1] for x, y in BUTTONS.values()]
    holes += [box(x, y, px.length(38), px.length(80), px.length(38)) for x, y in SWITCHES.values()]
    holes += [box(x, y, px.length(78), px.length(38), px.length(38)) for (x, y), _ in CAPSULES.values()]
    panel = finish(plate([panel_outline()] + holes, PANEL_TOP, 0.03, 0.005), "panel", PANEL)
    # Dark floor seen through the gaps around the controls.
    for index, hole in enumerate(holes):
        finish(plate([hole], FACE + 0.004, 0.02), f"well_{index}", WELL)
    # Raised lips around the switch slots and the two rubber buttons.
    for index, hole in enumerate(holes[2:]):
        middle = np.mean(hole, axis=0)
        grown = [tuple(p + 0.05 * (p - middle) / np.hypot(*(p - middle))) for p in np.asarray(hole)]
        finish(plate([grown, hole], FACE + 0.045, 0.06, 0.012), f"lip_{index}", PANEL)
    return panel


def build_buttons(panel):
    cap = [
        (BUTTON_RADIUS, -0.2), (BUTTON_RADIUS, 0.24), (BUTTON_RADIUS - 0.02, 0.28),
        (BUTTON_RADIUS - 0.06, 0.31), (0.3, 0.3), (0.02, 0.29),
    ]
    for name, (x, y) in BUTTONS.items():
        finish(lathe(cap, x, y, FACE), name, GREY)
    for name, ((x, y), text) in CAPSULES.items():
        half, radius = px.length(68), px.length(30)
        finish(plate([box(x, y, half, radius, radius)], FACE + 0.16, 0.4, 0.09), name, RUBBER)
        print_on(text, x, px(0, 860)[1], 0.56, panel, YELLOW, FONT)
    for name, (x, y) in SWITCHES.items():
        slot = plate([box(x, y, px.length(33), px.length(75), px.length(33))], FACE + 0.01, 0.02)
        finish(slot, f"slot_{name}", TRACK)
        lever = [(0.17, 0), (0.17, 0.3), (0.16, 0.36), (0.11, 0.43), (0.02, 0.45)]
        finish(lathe(lever, x, y - px.length(40), FACE - 0.05, 32), name, SLIDER)


def build_printing(panel):
    """Numerals over the buttons and the turbo speed dots."""
    top = PANEL_TOP + 0.01
    for x, y in (px(1404, 620), px(1430, 620), px(1636, 620)):
        finish(plate([box(x, y, 0.045, 0.27)], top, 0.03), "print_numeral", YELLOW, panel)
    for row, radius in enumerate((0.062, 0.05, 0.036)):
        for column in (-1, 0, 1):
            x, y = px(1523 + column * 40, 412 + row * 45)
            finish(disc(x, y, top - 0.015, radius, 0.03, 0.002, segments=20), "print_dot", ORANGE, panel)


def main():
    start_empty_scene()
    build_shell()
    panel = build_panel()
    build_disc_pad(*DPAD, FACE - 0.1, DPAD_RADIUS, px.length(46), GREY, rise=0.42)
    build_buttons(panel)
    build_printing(panel)
    x, _ = HOOD_CENTER
    cable = disc(x, 3.6, -0.1, 0.24, 1.8, 0.03, normal=Vector((0, 1, 0)), segments=24)
    finish(cable, "cable", RUBBER)
    export(output_path(), root="pad")


main()
