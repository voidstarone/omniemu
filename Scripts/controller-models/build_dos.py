"""Builds the Gravis PC GamePad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_dos.py \
        -- Sources/OmniEmu/Resources/pad_dos.usdz

The layout comes from an angled photo, flattened by solving for the camera
that makes the rows of grip bumps concentric circles and the four buttons a
square. That fit is good to about one percent. Logos are left off.
"""

import os
import sys

import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import (  # noqa: E402
    disc, export, finish, join, output_path, slab, start_empty_scene,
)
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from tracekit import arc, bend, build_quarters, clean, region, settle, split  # noqa: E402

SHELL = ("shell", (0.68, 0.65, 0.57), 0.5)
PURPLE = ("purple", (0.05, 0.022, 0.23), 0.35)
RED = ("red", (0.75, 0.017, 0.035), 0.35)
YELLOW = ("yellow", (0.95, 0.5, 0.03), 0.35)
GREEN = ("green", (0.01, 0.37, 0.2), 0.35)
BLUE = ("blue", (0.013, 0.08, 0.5), 0.35)
BRASS = ("brass", (0.45, 0.28, 0.08), 0.3)
BLACK = ("black", (0.01, 0.01, 0.011), 0.5)
CORD = ("cord", (0.36, 0.31, 0.24), 0.6)

FACE, BACK, PARTING = 1.0, -1.25, -0.55

# The shell is two round lobes on a straight bar, the same upside down.
PAD_CENTER, BUTTON_CENTER = (-4.93, 0.45), (4.93, -0.45)
LOBE_RADIUS = 3.76
BAR_HALF = 3.04

PAD_WELL, PAD_RADIUS = 2.1, 1.7
SPREAD = 1.54
CUP_RADIUS, CAP_RADIUS = 0.85, 0.62
BUTTONS = {
    "button_red": (-SPREAD, 0, RED), "button_blue": (0, SPREAD, BLUE),
    "button_green": (SPREAD, 0, GREEN), "button_yellow": (0, -SPREAD, YELLOW),
}

# Ends of the slanted seam across the face.
SEAM = ((2.56, 3.05), (-1.61, -2.9))

# Rings of grip bumps: radius, first and last angle, count.
BUMP_RINGS = ((3.44, 117, 241, 11), (3.0, 112, 246, 12))


def half_outline():
    """Left lobe and lower edge: the lobe swells above the bar behind a
    concave crease and flattens into it below."""
    cx, cy = PAD_CENTER
    lobe = arc(cx, cy, LOBE_RADIUS, 55, 180, 40)
    flattened = [
        (x, cy + (y - cy) * (cy + BAR_HALF) / LOBE_RADIUS)
        for x, y in arc(cx, cy, LOBE_RADIUS, 183, 270, 30)
    ]
    crease = bend((1.3, -BAR_HALF), (2.07, -BAR_HALF), (2.77, -3.53), 10)
    return lobe + flattened + crease[:-1]


OUTLINE = half_outline() + [(-x, -y) for x, y in half_outline()]


def dish(x, y, z, center, radius, depth):
    """Round bowl with steep walls and a flat floor."""
    distance = np.hypot(x - center[0], y - center[1])
    slope = np.clip((radius - distance) / 0.4, 0, 1)
    return np.maximum(distance - radius, FACE - depth * np.sin(slope * np.pi / 2) - z)


def body(x, y, z):
    solid = intersect(intersect(region(OUTLINE, x, y), z - FACE, 0.28), BACK - z, 0.35)
    solid = subtract(solid, dish(x, y, z, PAD_CENTER, PAD_WELL, 0.42), 0.06)
    for dx, dy, _ in BUTTONS.values():
        center = (BUTTON_CENTER[0] + dx, BUTTON_CENTER[1] + dy)
        solid = subtract(solid, dish(x, y, z, center, CUP_RADIUS, 0.3), 0.05)
    return solid


def build_shell():
    low, high = (-9, -4.5, -1.4), (9, 4.5, 1.2)
    whole = clean(mesh_field(body, low, high, 0.05, 34_000), 1.0)
    front, back = split(whole, (0, 0, PARTING), (0, 0, 1), 0.04)
    settle(finish(back, "body_back", SHELL))
    (ax, ay), (bx, by) = SEAM
    left, right = split(front, (ax, ay, 0), (by - ay, ax - bx, 0), 0.05)
    settle(finish(left, "body_left", SHELL))
    settle(finish(right, "body_right", SHELL))


def pad(x, y, z):
    """Disc with a scoop on each diagonal, deepest at the rim, and a hole for
    the screw-in stick."""
    dx, dy = x - PAD_CENTER[0], y - PAD_CENTER[1]
    distance = np.hypot(dx, dy)
    from_diagonal = np.abs(np.arctan2(np.abs(dy), np.abs(dx)) - np.pi / 4)
    scoop = np.maximum(np.cos(np.minimum(from_diagonal / np.radians(25), 1) * np.pi / 2), 0)
    reach = np.clip((distance - 0.45) / (PAD_RADIUS - 0.45), 0, 1)
    top = FACE + 0.26 - 0.22 * scoop * reach
    solid = intersect(intersect(distance - PAD_RADIUS, z - top, 0.06), FACE - 0.42 - z)
    return subtract(solid, distance - 0.38, 0.04)


def build_pad():
    build_quarters(pad, *PAD_CENTER, PAD_RADIUS + 0.1, FACE - 0.5, FACE + 0.4, PURPLE)
    ring = [(0.37, -0.3), (0.37, 0.16), (0.26, 0.12), (0.26, -0.25)]
    finish(lathe(ring, *PAD_CENTER, FACE), "stick_socket", BRASS)
    finish(disc(*PAD_CENTER, FACE - 0.02, 0.25, 0.04, 0.005), "stick_hole", BLACK)


def build_buttons():
    cap = [
        (CAP_RADIUS, -0.35), (CAP_RADIUS, 0.1), (CAP_RADIUS - 0.02, 0.15),
        (CAP_RADIUS - 0.08, 0.19), (0.3, 0.17), (0.02, 0.16),
    ]
    for name, (dx, dy, spec) in BUTTONS.items():
        finish(lathe(cap, BUTTON_CENTER[0] + dx, BUTTON_CENTER[1] + dy, FACE), name, spec)


def build_details():
    bumps = []
    for (cx, cy), turn in ((PAD_CENTER, 0), (BUTTON_CENTER, 180)):
        for radius, start, end, count in BUMP_RINGS:
            for angle in np.radians(np.linspace(start, end, count) + turn):
                x, y = radius * np.cos(angle), radius * np.sin(angle)
                # The rings flatten with the outline on the straight side.
                y *= (cy + BAR_HALF) / LOBE_RADIUS if cy > 0 and y < 0 else 1
                y *= (BAR_HALF - cy) / LOBE_RADIUS if cy < 0 and y > 0 else 1
                x, y = x + cx, y + cy
                bumps.append(lathe([(0.085, -0.02), (0.075, 0.03), (0.045, 0.06), (0.01, 0.07)], x, y, FACE, 12))
    finish(join(bumps), "grip_bumps", SHELL)
    # The two-or-four-button switch on the lower edge.
    finish(slab(-2.9, -BAR_HALF, PARTING, (0.75, 0.06, 0.3), 0.02), "mode_slot", BLACK)
    finish(slab(-2.8, -BAR_HALF - 0.1, PARTING - 0.05, (0.3, 0.25, 0.2), 0.03), "mode_switch", BLACK)
    cord = disc(0.8, BAR_HALF + 0.7, -0.2, 0.25, 1.8, 0.03, normal=Vector((0, 1, 0)), segments=24)
    finish(cord, "cable", CORD)


def main():
    start_empty_scene()
    build_shell()
    build_pad()
    build_buttons()
    build_details()
    export(output_path(), root="pad")


main()
