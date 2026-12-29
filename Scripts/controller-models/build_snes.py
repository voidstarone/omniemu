"""Builds the US Super Nintendo pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_snes.py \
        -- Sources/OmniEmu/Resources/pad_snes.usdz

Traced from a straight-on photo of the SNS-005, in that photo's pixels. The
console's wordmark is left off. Units are centimetres.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, join, output_path, start_empty_scene  # noqa: E402
from nintendokit import (  # noqa: E402
    LEFT, Photo, arc, cable, cap, circle, cross, dpad_arrows, even_shading, flat, label_control,
    lettering, plate, rounded_box, screw_holes, shapes, srgb, stadium, stamp, strokes,
)
from partskit import build_cross, lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, subtract  # noqa: E402

SHELL = ("shell", srgb("#cbcacb"), 0.55)
SHELL_BACK = ("shell_back", srgb("#c4c3c4"), 0.6)
SHOULDER = ("shoulder", srgb("#bdbcbf"), 0.45)
ENGRAVING = ("engraving", srgb("#8f8e93"), 0.6)
PANEL = ("panel", srgb("#a5a3ac"), 0.6)
WELL = ("well", srgb("#1c1c1e"), 0.8)
DPAD = ("dpad", srgb("#4b4b4d"), 0.55)
DPAD_ARROW = ("dpad_arrow", srgb("#68686b"), 0.55)
RUBBER = ("rubber", srgb("#434446"), 0.75)
LAVENDER = ("button_lavender", srgb("#b4a9ea"), 0.25)
PURPLE = ("button_purple", srgb("#5440ad"), 0.25)
PANEL_INK = ("panel_ink", srgb("#e2e1e6"), 0.6)
SHELL_INK = ("shell_ink", srgb("#96949d"), 0.6)

PHOTO = Photo(origin=(953, 508), pixels_per_cm=126)
FACE_Z, BACK_Z, SEAM_Z = 0.95, -1.0, -0.2
WELL_Z = 0.8

LOBE_X, LOBE_RADIUS = 4.13, 3.055
DPAD_AT = PHOTO.point(427, 510)
DISH_RADIUS = 1.71
PANEL_AT, PANEL_RADIUS = PHOTO.point(1472, 508), 2.7
FACE_BUTTONS = {
    "x": (PHOTO.point(1473, 376), LAVENDER), "y": (PHOTO.point(1300, 509), LAVENDER),
    "a": (PHOTO.point(1647, 509), PURPLE), "b": (PHOTO.point(1474, 644), PURPLE),
}
BUTTON_RADIUS = 0.53
PILLS = {
    "select": (PHOTO.point(740, 602), PHOTO.point(828, 530)),
    "start": (PHOTO.point(938, 602), PHOTO.point(1026, 530)),
}
SCREWS = [(-2.95, 1.9), (2.95, 1.9), (-5.75, -0.35), (5.75, -0.35), (0, -1.55)]


def half_outline():
    """Right half of the silhouette, from the top centre round the lobe to
    the waist."""
    waist = PHOTO.points([(1240, 817), (1222, 810), (1200, 806.5), (1170, 806)])
    return [(0, 3.055)] + arc(LOBE_X, 0, LOBE_RADIUS, 90, -124, 60) + waist


OUTLINE = half_outline() + [(-x, y) for x, y in reversed(half_outline()) if x > 0]
CROSS_WELL = cross(*DPAD_AT, 1.26, 0.46, 0.12)
FRAMES = [
    stadium(*FACE_BUTTONS["y"][0], *FACE_BUTTONS["x"][0], 0.71),
    stadium(*FACE_BUTTONS["b"][0], *FACE_BUTTONS["a"][0], 0.71),
]


def outline_distance(x, y):
    return flat(lambda u, v: polygon_distance(OUTLINE, u, v), x, y)


def body(x, y, z):
    edge = outline_distance(x, y)
    return intersect(intersect(edge, z - FACE_Z, 0.28), BACK_Z - z, 0.5)


def wells(x, y, z):
    """Openings for the controls, the dish round the d-pad and the bed of
    the coloured panel."""
    def openings(u, v):
        holes = [polygon_distance(CROSS_WELL, u, v)]
        holes += [polygon_distance(stadium(*a, *b, 0.23), u, v) for a, b in PILLS.values()]
        holes += [np.hypot(u - cx, v - cy) - BUTTON_RADIUS - 0.04 for (cx, cy), _ in FACE_BUTTONS.values()]
        return np.minimum.reduce(holes)

    def panel_bed(u, v):
        frames = np.minimum(*(polygon_distance(frame, u, v) for frame in FRAMES))
        return np.maximum(np.hypot(u - PANEL_AT[0], v - PANEL_AT[1]) - PANEL_RADIUS - 0.035, 0.035 - frames)

    cuts = np.maximum(flat(openings, x, y), WELL_Z - z)
    bed = np.maximum(flat(panel_bed, x, y), FACE_Z - 0.12 - z)
    from_dpad = np.hypot(x - DPAD_AT[0], y - DPAD_AT[1])
    dish = np.maximum(from_dpad - DISH_RADIUS, FACE_Z - 0.07 + 0.03 * (from_dpad / DISH_RADIUS) ** 2 - z)
    return np.minimum(np.minimum(cuts, bed), dish)


def shoulder(x, y, z):
    """Shoulder button following the top of a lobe, standing a little proud."""
    edge = outline_distance(x, y) - 0.14
    across = np.maximum(np.abs(x) - 5.62, 2.52 - np.abs(x))
    return intersect(intersect(edge, np.maximum(across, 1.9 - y), 0.07), np.abs(z + 0.17) - 0.47, 0.1)


def build_shell():
    low, high = (-7.4, -3.3, -1.2), (7.4, 3.3, 1.15)

    def shell(x, y, z):
        return subtract(subtract(body(x, y, z), wells(x, y, z), 0.03), shoulder(x, y, z) - 0.035, 0.03)

    def face(x, y, z):
        return intersect(shell(x, y, z), SEAM_Z - z, 0.045)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - SEAM_Z, 0.045)

    front_part = even_shading(finish(mesh_field(face, low, high, 0.045, 18_000), "body", SHELL))
    back_part = even_shading(finish(mesh_field(back, low, high, 0.06, 6_000), "body_back", SHELL_BACK))
    floors = [cross(*DPAD_AT, 1.3, 0.5, 0.1), circle(*PANEL_AT, PANEL_RADIUS + 0.03, 96)]
    floors += [stadium(*a, *b, 0.26) for a, b in PILLS.values()]
    floors = [plate([floor], WELL_Z - 0.1, WELL_Z + 0.04, 0.01, segments=0) for floor in floors]
    finish(join(floors), "wells", WELL)
    return front_part, back_part


def build_panel():
    outlines = [circle(*PANEL_AT, PANEL_RADIUS, 96), *FRAMES]
    return finish(plate(outlines, FACE_Z - 0.2, FACE_Z + 0.004, 0.012), "panel", PANEL)


def build_face_buttons(panel):
    for name, ((x, y), color) in FACE_BUTTONS.items():
        hollow = name in "xy"
        crown = -0.09 if hollow else 0.07
        button = cap(x, y, FACE_Z, BUTTON_RADIUS, 0.3 if hollow else 0.24, crown, 0.06, 0.5)
        finish(button, f"button_{name}", color)
    for text, pixel in (("X", (1584, 291)), ("A", (1759, 430)), ("Y", (1192, 584)), ("B", (1367, 724))):
        sheet = lettering(text, 0.24, 0.38, slant=0.2)
        stamp(sheet, f"print_{text.lower()}", PANEL_INK, panel, (*PHOTO.point(*pixel), 0))


def build_pills(plate_part):
    for name, (a, b) in PILLS.items():
        finish(plate([stadium(*a, *b, 0.185)], WELL_Z, FACE_Z + 0.16, 0.09), f"button_{name}", RUBBER)
    for text, pixel, width in (("SELECT", (773, 697), 0.98), ("START", (971, 697), 0.85)):
        sheet = lettering(text, width, 0.25, slant=0.2)
        stamp(sheet, f"print_{text.lower()}", SHELL_INK, plate_part, (*PHOTO.point(*pixel), 0))


def build_dpad():
    cx, cy = DPAD_AT
    build_cross(cx, cy, FACE_Z - 0.05, 1.18, 0.415, DPAD, rise=0.32)
    dpad_arrows(cx, cy, 0.8, 0.42, DPAD_ARROW)
    hub = [(0.24, -0.1), (0.24, 0.0), (0.18, -0.012), (0.1, -0.028), (0.01, -0.035)]
    finish(lathe(hub, cx, cy, FACE_Z + 0.21), "dpad_hub", DPAD)


def build_shoulders():
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        low = (min(side * 2.4, side * 5.8), 1.7, -0.8)
        high = (max(side * 2.4, side * 5.8), 3.4, 0.5)
        part = finish(mesh_field(shoulder, low, high, 0.04, 2_500), f"shoulder_{suffix}", SHOULDER)
        # Read from the back edge, as it faces the player from above.
        label_control(letter, part, ENGRAVING, (side * 3.7, 0, -0.17), 0.24, 0.42, up=(0, 0, -1))


def build_back(back):
    screw_holes(SCREWS, 0.15, WELL, back)
    frame = strokes(rounded_box(-1.85, 1.1, 1.85, 2.55, 0), 0.03, closed=True)
    stamp(shapes(frame), "rating_plate", ENGRAVING, back, (0, 0, 0), right=LEFT)


def main():
    start_empty_scene()
    front, back = build_shell()
    panel = build_panel()
    build_face_buttons(panel)
    build_pills(front)
    build_dpad()
    build_shoulders()
    build_back(back)
    finish(plate([rounded_box(-0.24, 2.94, 0.22, 3.1, 0.02)], 0.1, FACE_Z - 0.03, 0.01), "strain_relief", SHELL)
    finish(cable(0, 3.0, 0.4, 0.2, 0.9, -0.12), "cable", RUBBER)
    export(output_path(), root="pad")


main()
