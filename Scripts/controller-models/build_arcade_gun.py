"""Builds Sega's revolver-shaped arcade light gun and a slice of control
panel, and exports them as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_gun.py \
        -- Sources/OmniEmu/Resources/gun_arcade.usdz

This is the gun of The House of the Dead, Virtua Cop and other Sega cabinets.
Outlines are traced from a photo of its replacement shell, left side, turned
level and scaled to 1300 pixels wide; the trigger is traced from a photo of
the spare part. No published size was found, so the scale is set by the grip,
making the gun 22 cm long. The real gun has only a trigger: buttons 2 and 3
are an addition, because games number them. The moulded lettering is left off.
"""

import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import (  # noqa: E402
    FONT, HOUSING, PANEL, PRINTING, STEEL, TOP, YELLOW, build_button,
)
from gunkit import LEFT, RIGHT, barrel, side_button, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    apply_modifiers, disc, export, finish, join, output_path, slab, start_empty_scene,
)
from partskit import legend  # noqa: E402
from tracekit import Trace, box, plate, print_on, recenter, rounded  # noqa: E402

RED = ("gun_red", (0.7, 0.012, 0.014), 0.3)
TRIGGER_RED = ("trigger_red", (0.42, 0.006, 0.008), 0.35)
BLACK = ("gun_black", (0.008, 0.008, 0.009), 0.4)
GROOVE = ("groove", (0.2, 0.004, 0.005), 0.6)

PIXELS_PER_CM = 39
TRACE = Trace((660, 380), PIXELS_PER_CM)

UPPER_HALF, MIDDLE_HALF, LOWER_HALF, SLAB_HALF = 1.6, 1.4, 1.72, 2.0
FRAME_HALF, GUARD_HALF, GRIP_HALF = 1.5, 0.8, 1.65

UPPER = [
    (289, 47), (313, 47), (334, 30), (349, 30), (359, 49), (375, 72), (820, 72), (825, 45), (1009, 45),
    (1009, 174), (923, 174), (889, 144), (864, 141), (579, 135), (367, 135), (312, 168), (289, 168),
    (278, 129), (275, 111), (285, 62),
]
REAR_SIGHT = [(838, 60), (846, 43), (861, 25), (942, 25), (968, 44), (975, 60)]
MIDDLE = [(303, 130), (306, 230), (662, 230), (662, 130)]
DRUM_WINDOW = [(650, 130), (655, 260), (669, 305), (887, 305), (889, 130)]
SHROUD = [(614, 118), (585, 138), (583, 158), (602, 173), (860, 173), (860, 118)]
LOWER = [
    (270, 242), (306, 220), (364, 191), (654, 191), (654, 313), (275, 309), (275, 300), (282, 293),
    (280, 283), (272, 276), (272, 269), (281, 262), (279, 253), (270, 250),
]
WINDOW = [(431, 178), (618, 178), (618, 238), (431, 236)]
FLUTES = [
    [(263, 265), (611, 268), (616, 273), (611, 278), (263, 275)],
    [(263, 291), (611, 294), (616, 299), (611, 304), (263, 301)],
]
SHIELD = [(864, 138), (890, 144), (890, 303), (864, 283)]
GUARD = [(668, 280), (668, 395), (676, 407), (832, 440), (856, 436), (915, 405), (915, 280)]
GUARD_HOLE = [
    (715, 305), (870, 305), (889, 322), (890, 384), (838, 414), (818, 415), (755, 401), (726, 382),
    (709, 357), (705, 331),
]
FRAME = [(889, 144), (923, 170), (1011, 170), (1031, 229), (1060, 260), (1060, 420), (906, 408), (889, 305)]
GRIP = [
    (906, 285), (1010, 240), (1031, 229), (1084, 227), (1081, 339), (1088, 356), (1125, 413), (1157, 474),
    (1182, 537), (1190, 569), (1185, 635), (1177, 669), (1159, 687), (1059, 707), (1050, 724), (984, 734),
    (967, 724), (960, 707), (967, 681), (957, 531), (954, 454), (941, 434), (906, 411),
]
GRIP_PANEL = [
    (991, 422), (1044, 413), (1088, 468), (1122, 537), (1131, 589), (1135, 658), (1014, 675), (1006, 488),
]
LEDGE = [(919, 313), (928, 299), (979, 285), (1005, 272), (1017, 276), (1014, 322), (928, 321)]
POCKET = [(909, 198), (982, 198), (1003, 216), (1003, 244), (928, 259), (910, 227)]
HAMMER = [(1034, 45), (1066, 44), (1073, 50), (1100, 141), (1097, 173), (1037, 174)]
HAMMER_NECK = [(1000, 66), (1040, 66), (1040, 160), (1000, 160)]
TRIGGER = [
    (828, 290), (880, 290), (877, 322), (862, 350), (838, 371), (812, 382), (804, 377), (822, 353), (831, 325),
]

# Screw centres and the height of the wall they sit in.
SCREWS = [
    (313, 101, UPPER_HALF), (481, 109, UPPER_HALF), (937, 138, UPPER_HALF), (300, 287, LOWER_HALF),
    (687, 389, GUARD_HALF), (1041, 465, GRIP_HALF - 0.16), (1000, 671, GRIP_HALF), (1158, 625, GRIP_HALF - 0.12),
]

PANEL_CENTER, PANEL_HALF = (-5.7, -4.7), (5.0, 4.0)


def combine(obj, others, operation):
    """Boolean with throwaway objects."""
    for other in others:
        modifier = obj.modifiers.new("cut", "BOOLEAN")
        modifier.operation = operation
        modifier.solver = "EXACT"
        modifier.object = other
        apply_modifiers(obj)
        bpy.data.objects.remove(other)
    return obj


def across(outline, half_width, edge):
    """A traced plate across the gun's middle."""
    return side_plate(TRACE, [outline], half_width, edge)


def recesses(outline, half_width, depth, edge=0.0):
    """Cutters for a shape sunk into both side walls."""
    return [
        plate([TRACE.outline(outline)], side * (half_width - depth) + (2 if side == LEFT else 0), 2, edge)
        for side in (LEFT, RIGHT)
    ]


def wells(half_width):
    """Cutters for the screw holes in the walls of this height."""
    return [
        disc(*TRACE(x, y), side * half, 0.25, 0.9, 0.01, normal=Vector((0, 0, side)), segments=24)
        for x, y, half in SCREWS if half == half_width for side in (LEFT, RIGHT)
    ]


def tube(y, radius, start, end, edge=0.02):
    """A cylinder along the gun; all in pixels."""
    return barrel(TRACE, (start + end) / 2, y, radius / PIXELS_PER_CM, (end - start) / PIXELS_PER_CM, edge)


def build_upper():
    upper = combine(across(UPPER, UPPER_HALF, 0.12), wells(UPPER_HALF), "DIFFERENCE")
    middle = across(MIDDLE, MIDDLE_HALF, 0.08)
    window = across(DRUM_WINDOW, 1.1, 0.05)
    shroud = across(SHROUD, SLAB_HALF, 0.14)
    rear_sight = across(REAR_SIGHT, 1.0, 0.1)
    rib = tube(86, 39, 350, 830)
    nose = combine(tube(86, 24, 266, 300, 0.12), [tube(86, 15, 250, 276)], "DIFFERENCE")
    lower = across(LOWER, LOWER_HALF, 0.1)
    combine(lower, recesses(WINDOW, LOWER_HALF, 0.22), "DIFFERENCE")
    for flute in FLUTES:
        combine(lower, recesses(flute, LOWER_HALF, 0.16), "DIFFERENCE")
    combine(lower, wells(LOWER_HALF), "DIFFERENCE")
    neck = across(HAMMER_NECK, 1.05, 0.08)
    hammer = across(HAMMER, 1.45, 0.14)
    shield = across(SHIELD, 1.62, 0.08)
    finish(recenter(join([
        middle, window, shroud, rear_sight, rib, nose, lower, neck, hammer, shield, upper,
    ])), "body", RED)
    finish(tube(86, 15.2, 270, 272), "nose_bore", BLACK)


def build_muzzle():
    muzzle = combine(tube(164, 40, 231, 315, 0.14), [tube(164, 29, 200, 262)], "DIFFERENCE")
    finish(recenter(muzzle), "muzzle", RED)
    finish(tube(164, 29.5, 252, 255), "muzzle_lens", BLACK)


def build_drum():
    """The revolver's drum, with its two turned grooves."""
    pieces = [tube(211, 69, start, end, 0.05) for start, end in ((666, 784), (787, 834), (838, 862))]
    finish(recenter(join([*pieces, tube(211, 66, 667, 861)])), "drum", RED)


def build_grip():
    guard = side_plate(TRACE, [rounded(GUARD, 6, 3), smooth_outline(GUARD_HOLE, 1)], GUARD_HALF, 0.1)
    combine(guard, wells(GUARD_HALF), "DIFFERENCE")
    strap = across([(664, 283), (892, 283), (892, 306), (668, 306)], MIDDLE_HALF, 0.06)
    frame = across(FRAME, FRAME_HALF, 0.08)
    combine(frame, recesses(POCKET, FRAME_HALF, 0.14), "DIFFERENCE")
    ledge = across(rounded(LEDGE, 5, 3), GRIP_HALF + 0.22, 0.14)
    grip = across(rounded(GRIP, 14, 4), GRIP_HALF, 0.42)
    combine(grip, recesses(rounded(GRIP_PANEL, 8, 4), GRIP_HALF, 0.16), "DIFFERENCE")
    for half in (GRIP_HALF, GRIP_HALF - 0.12, GRIP_HALF - 0.16):
        combine(grip, wells(half), "DIFFERENCE")
    finish(recenter(join([guard, strap, frame, ledge, grip])), "grip", RED)

    heads = [
        disc(*TRACE(x, y), side * (half - 0.36), 0.21, 0.1, 0.03, normal=Vector((0, 0, side)), segments=20)
        for x, y, half in SCREWS for side in (LEFT, RIGHT)
    ]
    # One more screw sits in the drum's lower edge.
    heads += [disc(*TRACE(808, 274), side * 1.15, 0.24, 0.3, 0.03, normal=Vector((0, 0, side)), segments=20)
              for side in (LEFT, RIGHT)]
    finish(join(heads), "screws", BLACK)


def build_controls():
    finish(across(smooth_outline(TRIGGER, 2), 0.42, 0.12), "trigger", TRIGGER_RED)
    for number, x in ((2, 722), (3, 788)):
        rim = side_button(TRACE, x, 145.5, LEFT, SLAB_HALF, 0.64, 0.07, 0.03)
        finish(rim, f"ring_button_{number}", GROOVE)
        button = finish(side_button(TRACE, x, 145.5, LEFT, SLAB_HALF, 0.53, 0.32, 0.08), f"button_{number}", BLACK)
        cx, cy = TRACE(x, 145.5)
        legend(str(number), cx, cy, SLAB_HALF + 0.315, 0.62, button, PRINTING, FONT)


def build_panel():
    """A slice of the cabinet's panel under the barrel, facing the viewer."""
    x, y = PANEL_CENTER
    w, h = PANEL_HALF
    housing = slab(x, y, -2.3, (2 * w + 1.1, 2 * h + 1.1, 4.6), 0.3)
    finish(housing, "panel_housing", HOUSING)
    panel = finish(plate([box(x, y, w, h, 0.45)], TOP, 0.2, 0.04), "panel", PANEL)
    for name, text, offset in (("button_coin", "COIN", -2.3), ("button_start", "START", 2.3)):
        build_button(name, x + offset, y + 0.55, 1.35, YELLOW)
        print_on(text, x + offset, y - 1.6, 0.72, panel, PRINTING, FONT)
    corners = [(x + sx * (w - 0.6), y + sy * (h - 0.6)) for sx in (-1, 1) for sy in (-1, 1)]
    finish(join([disc(cx, cy, TOP + 0.03, 0.26, 0.1, 0.03, segments=20) for cx, cy in corners]), "panel_screws", STEEL)


def curve_point(points, t):
    """A point and its direction on a Bezier curve of any degree."""
    points = [Vector(p) for p in points]
    while len(points) > 2:
        points = [a.lerp(b, t) for a, b in zip(points, points[1:])]
    return points[0].lerp(points[1], t), (points[1] - points[0]).normalized()


def build_hose():
    """The steel hose from the butt into the cabinet."""
    path = [(8.9, -8.6, 0), (8.9, -13.8, 0), (3.2, -13.6, -1.5), (3.6, -6.6, -2.3), (-0.6, -6.6, -2.3)]
    rings = []
    for index in range(64):
        (x, y, z), direction = curve_point(path, index / 63)
        rings.append(disc(x, y, z, 0.4, 0.21, 0.07, normal=direction, segments=20))
    (x, y, z), direction = curve_point(path, 0)
    collar = disc(x, y - 0.35, z, 0.58, 0.7, 0.08, normal=direction, segments=32)
    socket = disc(-0.1, -6.6, -2.3, 0.7, 0.5, 0.08, normal=Vector((1, 0, 0)), segments=32)
    finish(join([*rings, collar, socket]), "hose", STEEL)


def main():
    start_empty_scene()
    build_upper()
    build_muzzle()
    build_drum()
    build_grip()
    build_controls()
    build_panel()
    build_hose()
    export(output_path(), root="gun")


main()
