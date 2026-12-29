"""Builds the Sega Master System control pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_sms.py \
        -- Sources/OmniEmu/Resources/pad_sms.usdz

Traced from a three-quarter photo of the pad after straightening its face.
The logo is left off. Units are centimetres.
"""

import os
import sys

import bpy
import numpy as np
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, output_path, slab, start_empty_scene  # noqa: E402
from nintendokit import plate, strokes  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from segakit import FONTS, flat_cap, mark, triangle, write  # noqa: E402
from tracekit import box, clean, recenter, region, rounded, settle, slice_off  # noqa: E402

SHELL = ("shell", (0.03, 0.03, 0.032), 0.5)
LABEL = ("label", (0.004, 0.004, 0.005), 0.25)
GREY = ("label_grey", (0.16, 0.16, 0.17), 0.45)
RED = ("label_red", (0.62, 0.03, 0.015), 0.45)
WHITE = ("legend_white", (0.85, 0.85, 0.85), 0.5)
RUBBER = ("rubber", (0.022, 0.022, 0.024), 0.45)
HOLE = ("hole", (0.003, 0.003, 0.003), 0.8)
SERIF = f"{FONTS}/Times New Roman Bold.ttf"

# The pad is about 13.6 cm wide. The straightened photo is 6 percent too
# flat, which the square d-pad gives away.
PIXELS_PER_CM = 95.6
STRETCH = 1.06
ORIGIN = (710, 310)


def px(x, y):
    return ((x - ORIGIN[0]) / PIXELS_PER_CM, (ORIGIN[1] - y) * STRETCH / PIXELS_PER_CM)


def cm(pixels):
    return pixels / PIXELS_PER_CM


HALF_WIDTH, HALF_HEIGHT = 6.85, 2.75
FACE, FLOOR, BACK = 1.05, 0.72, -1.25
PARTING = -0.55
# The label lies in a channel that runs out over both long edges on the left
# and narrows between two rails on the right.
CHANNEL = [px(*p) for p in (
    (150, -60), (682, -60), (682, 203), (1338, 203), (1338, 472), (672, 472), (672, 680), (150, 680),
)]
LABEL_OUTLINE = [px(*p) for p in (
    (168, 74), (672, 74), (672, 220), (1328, 220), (1328, 458), (662, 458), (662, 552), (168, 552),
)]
PAD, PAD_HALF, PAD_CORNER = px(421, 318), cm(163), 1.05
BUTTONS = {"button_1": px(984, 363), "button_2": px(1185, 363)}
BUTTON_RADIUS = cm(65)
SQUARES = [px(421, 318), px(984, 364), px(1185, 364)]


def shell(x, y, z):
    # The sides lean in slightly toward the face.
    lean = 0.05 * (z - PARTING)
    outline = region(box(0, 0, HALF_WIDTH, HALF_HEIGHT, 0.16), x, y) + np.abs(lean)
    solid = intersect(intersect(outline, z - FACE, 0.09), BACK - z, 0.12)
    slope = 0.75 * (z - FLOOR)
    solid = subtract(solid, np.maximum(region(CHANNEL, x, y) - slope, FLOOR - z), 0.03)
    wells = region(box(*PAD, PAD_HALF + 0.12, PAD_HALF + 0.12, PAD_CORNER), x, y)
    for bx, by in BUTTONS.values():
        wells = np.minimum(wells, np.hypot(x - bx, y - by) - BUTTON_RADIUS - 0.1)
    solid = subtract(solid, np.maximum(wells, 0.35 - z))
    seam = np.maximum(np.abs(z - PARTING) - 0.02, -outline - 0.05)
    return subtract(solid, seam)


def build_label():
    """The printed plate with its frames, stripes and coloured fields."""
    holes = [box(*PAD, PAD_HALF + 0.1, PAD_HALF + 0.1, PAD_CORNER)]
    holes += [box(x, y, BUTTON_RADIUS + 0.09, BUTTON_RADIUS + 0.09, BUTTON_RADIUS + 0.09) for x, y in BUTTONS.values()]
    top = FLOOR + 0.03
    label = finish(plate([LABEL_OUTLINE] + holes, FLOOR - 0.05, top, 0.005), "label", LABEL)

    def field(outlines, name, spec, height=0.012):
        return finish(plate(outlines, top - 0.01, top + height, 0.002, 1), name, spec)

    x, y = SQUARES[0]
    half_x, half_y = cm(216), cm(192) * STRETCH
    field([box(x, y, half_x, half_y), holes[0]], "pad_field", GREY)
    # Black diagonals split the field into four directions.
    near, far = 0.78, 0.995
    for sx in (-1, 1):
        for sy in (-1, 1):
            line = [(x + sx * half_x * t, y + sy * half_y * t) for t in (near, far)]
            field(strokes(line, 0.09), "pad_diagonal", LABEL, 0.02)
    for (bx, by), hole in zip(SQUARES[1:], holes[1:]):
        field([box(bx, by, cm(95), cm(88) * STRETCH), hole], "label_field", GREY)
        field([box(bx, px(0, 255)[1], cm(95), cm(15))], "label_bar", RED)
    # Red frame, open at the top for the title.
    left, bottom = px(192, 523)
    right, upper = px(651, 109)
    corners = rounded([(right, upper), (right, bottom), (left, bottom), (left, upper)], 0.22)
    gap, middle = cm(168), (left + right) / 2
    path = [(middle + gap, upper)] + corners + [(middle - gap, upper)]
    for index, piece in enumerate(strokes(path, 0.045)):
        field([piece], f"frame_{index}", RED)
    for step in range(21):
        field([box(px(662 + step * 10.6, 0)[0], px(0, 372)[1], 0.012, 0.97)], "stripe", WHITE)
    write("CONTROL PAD", middle, px(0, 109)[1], cm(306), cm(28), WHITE, label, font=SERIF, name="print_title")
    return top


def build_label_text(top):
    """Text over the coloured bars; the bars are thin, so it sits on them."""
    bars = [bpy.data.objects[name] for name in ("label_bar", "label_bar.001")]
    for text, x, width, bar in (("1", 946, 10, 0), ("START", 1022, 96, 0), ("2", 1150, 14, 1)):
        write(text, *px(x, 255), cm(width), cm(15), WHITE, bars[bar], name=f"print_{text.lower()}")
    grey = bpy.data.objects["pad_field"]
    x, y = PAD
    for turn, dx, dy in ((90, 0, cm(180) * STRETCH), (270, 0, -cm(180) * STRETCH), (180, -cm(203), 0), (0, cm(203), 0)):
        mark([triangle(x + dx, y + dy, 0.16, turn)], "print_arrow", WHITE, grey)


def build_pad():
    """Rounded square thumb pad with a hollow centre and raised ribs, split
    into four clickable quarters."""
    cx, cy = PAD

    def pad(x, y, z):
        dx, dy = x - cx, y - cy
        distance = np.hypot(dx, dy)
        top = FLOOR + 0.42 - 0.04 * distance
        for along, across in ((dx, dy), (dy, dx)):
            rib = np.maximum(np.abs(np.abs(along) - 1.13) - 0.25, np.abs(across) - 0.065)
            top = top + 0.075 * np.clip(-rib / 0.05, 0, 1)
        # Small raised wedges on the diagonals.
        wedge = np.hypot(np.abs(dx) - 0.92, np.abs(dy) - 0.88) - 0.11
        top = top + 0.05 * np.clip(-wedge / 0.05, 0, 1)
        top = top - 0.2 * np.sqrt(np.clip(1 - (distance / 0.62) ** 2, 0, 1))
        side = region(box(cx, cy, PAD_HALF, PAD_HALF, PAD_CORNER), x, y)
        return intersect(intersect(side, z - top, 0.08), 0.4 - z)

    reach = PAD_HALF + 0.1
    whole = mesh_field(pad, (cx - reach, cy - reach, 0.35), (cx + reach, cy + reach, 1.3), 0.03, 13_000)
    # Each quarter keeps the side of two diagonal planes its normals point to.
    for name, normals in {
        "up": ((1, 1), (-1, 1)), "down": ((1, -1), (-1, -1)),
        "left": ((-1, 1), (-1, -1)), "right": ((1, 1), (1, -1)),
    }.items():
        quarter = whole.copy()
        quarter.data = whole.data.copy()
        bpy.context.collection.objects.link(quarter)
        for nx, ny in normals:
            slice_off(quarter, (cx, cy, 0), (nx, ny, 0))
        settle(finish(recenter(quarter), f"dpad_{name}", RUBBER))
    bpy.data.objects.remove(whole)


def main():
    start_empty_scene()
    low, high = (-7.1, -3, -1.4), (7.1, 3, 1.2)
    settle(finish(clean(mesh_field(shell, low, high, 0.05, 30_000)), "body", SHELL))
    finish(slab(*PAD, 0.36, (3.9, 3.9, 0.04), 0.005), "pad_floor", HOLE)
    build_label_text(build_label())
    build_pad()
    for name, (x, y) in BUTTONS.items():
        flat_cap(name, x, y, 0.4, BUTTON_RADIUS, 0.66, RUBBER, hollow=0.03)
    cable = disc(HALF_WIDTH + 0.4, 1.3, 0.1, 0.22, 1.2, 0.03, normal=Vector((1, 0, 0)), segments=24)
    finish(cable, "cable", RUBBER)
    export(output_path(), root="pad")


main()
