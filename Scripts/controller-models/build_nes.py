"""Builds the Nintendo Entertainment System pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_nes.py \
        -- Sources/OmniEmu/Resources/pad_nes.usdz

Traced from a straight-on photo of the original rectangular NES-004, in that
photo's pixels. The maker's wordmark is left off. Units are centimetres.
"""

import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, join, output_path, start_empty_scene  # noqa: E402
from nintendokit import (  # noqa: E402
    LEFT, Photo, cable, cap, circle, cross, plate, rounded_box, screw_holes, shapes, srgb,
    stadium, stamp, strokes,
)
from partskit import build_cross, lathe  # noqa: E402

SHELL = ("shell", srgb("#cfcecb"), 0.5)
SHELL_BACK = ("shell_back", srgb("#c6c5c2"), 0.6)
LABEL = ("label", srgb("#2b2e30"), 0.7)
STRIPE = ("stripe", srgb("#a3a39c"), 0.7)
WELL = ("well", srgb("#101011"), 0.8)
DPAD = ("dpad", srgb("#18181a"), 0.3)
DPAD_ARROW = ("dpad_arrow", srgb("#55565a"), 0.5)
RUBBER = ("rubber", srgb("#2c2d2f"), 0.75)
RED = ("button_red", srgb("#c8161a"), 0.25)
INK = ("legend_red", srgb("#cf2f2c"), 0.6)

PHOTO = Photo(origin=(959, 517), pixels_per_cm=147.3)
BACK_Z, SEAM_Z, LABEL_Z, FACE_Z = -0.9, 0.0, 0.8, 0.85
SEAM = 0.012
WELL_Z = 0.3

DPAD_AT = PHOTO.point(368, 592)
BUTTONS = {"b": PHOTO.point(1325, 680), "a": PHOTO.point(1561, 680)}
PILLS = {"select": PHOTO.point(775, 678), "start": PHOTO.point(1010, 678)}
SCREWS = [(x, y) for y in (1.95, -1.9) for x in (-5.4, 0, 5.4)]

# The label's squared lettering as strokes on a unit box.
GLYPHS = {
    "A": [[(0, 0), (0, 0.75), (0.25, 1), (0.75, 1), (1, 0.75), (1, 0)], [(0, 0.4), (1, 0.4)]],
    "B": [[(0, 0), (0, 1), (0.8, 1), (0.92, 0.88), (0.92, 0.62), (0.8, 0.52), (0, 0.52)],
          [(0.8, 0.52), (1, 0.4), (1, 0.12), (0.88, 0), (0, 0)]],
    "C": [[(1, 1), (0.2, 1), (0, 0.8), (0, 0.2), (0.2, 0), (1, 0)]],
    "E": [[(1, 1), (0.2, 1), (0, 0.8), (0, 0.2), (0.2, 0), (1, 0)], [(0, 0.5), (0.9, 0.5)]],
    "L": [[(0, 1), (0, 0.2), (0.2, 0), (1, 0)]],
    "R": [[(0, 0), (0, 1), (0.8, 1), (1, 0.85), (1, 0.55), (0.8, 0.4), (0, 0.4)], [(0.6, 0.4), (1, 0)]],
    "S": [[(1, 1), (0.2, 1), (0, 0.85), (0, 0.65), (0.2, 0.5), (0.8, 0.5), (1, 0.35), (1, 0.15), (0.8, 0), (0, 0)]],
    "T": [[(0, 1), (1, 1)], [(0.5, 1), (0.5, 0)]],
}


def box(left, top, right, bottom, radius, **corners):
    """Rounded rectangle from the photo's pixel edges."""
    return rounded_box(*PHOTO.point(left, bottom), *PHOTO.point(right, top), radius, **corners)


BODY = box(53, 126, 1865, 908, 0.13)
LABEL_EDGE = box(109, 254, 1811, 853, 0.07)
CROSS_FRAME = cross(*DPAD_AT, 1.225, 0.527, 0.09)
CROSS_WELL = cross(*DPAD_AT, 1.13, 0.43, 0.05)
PILL_FRAME = box(645, 587, 1145, 767, 0.13)
PILL_TRAY = box(669, 611, 1121, 743, 0.05)


def pill(center, half_length, radius):
    x, y = center
    return stadium(x - half_length, y, x + half_length, y, radius)


def build_shell():
    """Two half shells; the face carries the label in a shallow recess and
    the frames around the controls stand flush with its rim."""
    back = finish(plate([BODY], BACK_Z, SEAM_Z - SEAM, 0.1), "body_back", SHELL_BACK)
    finish(plate([box(60, 133, 1858, 901, 0.1)], SEAM_Z - 0.2, WELL_Z, 0.01), "well", WELL)
    square = {
        name: rounded_box(x - 0.67, y - 0.67, x + 0.67, y + 0.67, 0.1) for name, (x, y) in BUTTONS.items()
    }
    pieces = [
        plate([BODY, LABEL_EDGE], SEAM_Z + SEAM, FACE_Z, 0.06),
        plate([CROSS_FRAME, CROSS_WELL], WELL_Z, FACE_Z + 0.02, 0.03),
        plate([PILL_FRAME, PILL_TRAY], WELL_Z, FACE_Z + 0.02, 0.03),
        plate([PILL_TRAY, *(pill(at, 0.31, 0.225) for at in PILLS.values())], WELL_Z, 0.74, 0.015),
        *(plate([square[name], circle(*at, 0.605)], WELL_Z, FACE_Z, 0.025) for name, at in BUTTONS.items()),
        plate([box(526, 127, 607, 153, 0.02)], 0.1, FACE_Z + 0.015, 0.01),
    ]
    finish(join(pieces), "body", SHELL)
    label = plate([LABEL_EDGE, CROSS_FRAME, PILL_FRAME, *square.values()], WELL_Z, LABEL_Z, 0.004)
    label = finish(label, "label", LABEL)
    return back, label


def build_stripes(label):
    round_off = 0.1
    for index, stripe in enumerate((
        rounded_box(*PHOTO.point(636, 340), *PHOTO.point(1144, 256), 0, bottom_radius=round_off),
        box(636, 367, 1144, 451, round_off),
        box(636, 479, 1144, 563, round_off),
        rounded_box(*PHOTO.point(637, 851), *PHOTO.point(1144, 805), round_off, bottom_radius=0),
    )):
        stamp(shapes([stripe]), f"stripe_{index}", STRIPE, label, (0, 0, 0))


def print_word(text, left, top, right, bottom, label):
    """The label's printing, filling a box given in the photo's pixels. It
    lies on the stripes, so it stands a little higher than them."""
    (x0, y0), (x1, y1) = PHOTO.point(left, bottom), PHOTO.point(right, top)
    weight = (y1 - y0) * 0.29
    x0, y0, x1, y1 = x0 + weight / 2, y0 + weight / 2, x1 - weight / 2, y1 - weight / 2
    pitch = (x1 - x0 + weight * 1.45) / len(text)
    width = pitch - weight * 1.45
    marks = []
    for index, letter in enumerate(text):
        for line in GLYPHS[letter]:
            marks += strokes([(x0 + index * pitch + u * width, y0 + v * (y1 - y0)) for u, v in line], weight)
    word = stamp(shapes(marks), f"print_{text.lower()}", INK, label, (0, 0, 0))
    word.location.y -= 0.01


def build_dpad():
    cx, cy = DPAD_AT
    build_cross(cx, cy, 0.76, 1.03, 0.335, DPAD, rise=0.3)
    # House-shaped arrows engraved in outline, tip outward.
    arrow = [(0.25, 0), (0, 0.24), (0, 0.13), (-0.2, 0.13), (-0.2, -0.13), (0, -0.13), (0, -0.24)]
    for name, c, s in (("right", 1, 0), ("up", 0, 1), ("left", -1, 0), ("down", 0, -1)):
        turned = [(x * c - y * s, x * s + y * c) for x, y in arrow]
        sheet = shapes(strokes(turned, 0.025, closed=True))
        control = bpy.data.objects[f"dpad_{name}"]
        stamp(sheet, f"legend_dpad_{name}", DPAD_ARROW, control, (cx + c * 0.68, cy + s * 0.68, 0))
    hub = [(0.26, -0.2), (0.26, 0.0), (0.235, 0.025), (0.2, 0.02), (0.13, -0.02), (0.06, -0.035), (0.01, -0.04)]
    finish(lathe(hub, cx, cy, 1.02), "dpad_hub", DPAD)


def build_buttons():
    for name, (x, y) in BUTTONS.items():
        finish(cap(x, y, FACE_Z, 0.545, 0.27, crown=-0.07, depth=0.5), f"button_{name}", RED)
    for name, at in PILLS.items():
        finish(plate([pill(at, 0.31, 0.195)], WELL_Z, 0.92, 0.07), f"button_{name}", RUBBER)


def build_back(back):
    screw_holes(SCREWS, 0.21, WELL, back)
    # Frame of the moulded rating plate.
    frame = strokes([(-5.2, -0.6), (-1.0, -0.6), (-1.0, 0.75), (-5.2, 0.75)], 0.03, closed=True)
    stamp(shapes(frame), "rating_plate", STRIPE, back, (-6.4, 0, 0), right=LEFT)


def main():
    start_empty_scene()
    back, label = build_shell()
    build_stripes(label)
    print_word("SELECT", 670, 505, 881, 534, label)
    print_word("START", 934, 505, 1126, 534, label)
    print_word("B", 1388, 803, 1430, 840, label)
    print_word("A", 1619, 803, 1667, 840, label)
    build_dpad()
    build_buttons()
    build_back(back)
    x, y = PHOTO.point(576, 140)
    finish(cable(x, y, 0.35, 0.23, 0.9, 0.12), "cable", RUBBER)
    export(output_path(), root="pad")


main()
