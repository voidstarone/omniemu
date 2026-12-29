"""Builds the NES Zapper light gun (NES-005, orange) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_zapper.py \
        -- Sources/OmniEmu/Resources/gun_zapper.usdz

Outlines are traced from a photo of the gun's left side, turned level and
scaled to 1400 pixels wide. That photo looks up at the gun a little, so parts
on the middle plane sit lower in it than the housing's near face; `MIDDLE`
moves them back. Scale: the real gun is 27.9 cm long. The printed logos are
left off.
"""

import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import LEFT, RIGHT, barrel, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    apply_modifiers, at, disc, export, finish, join, output_path, start_empty_scene,
)
from tracekit import Trace, plate, recenter  # noqa: E402

ORANGE = ("orange", (0.93, 0.085, 0.006), 0.35)
SHELL = ("shell", (0.66, 0.65, 0.6), 0.5)
TRIGGER = ("trigger", (0.012, 0.012, 0.014), 0.3)
BLACK = ("black", (0.01, 0.01, 0.011), 0.5)
HOLE = ("hole", (0.05, 0.045, 0.04), 0.8)

PIXELS_PER_CM = 49
FACE = Trace((700, 330), PIXELS_PER_CM)
# The same photo for parts on the gun's middle plane.
MIDDLE = Trace((692, 355), PIXELS_PER_CM)

HOUSING_HALF = 1.9
GRIP_HALF = 1.72
BARREL_AXIS, BARREL_RADIUS = 125, 1.05

HOUSING = [
    (451, 109), (755, 101), (912, 98), (922, 64), (1262, 57), (1284, 93), (1258, 150),
    (934, 160), (905, 218), (497, 187),
]
GRIP = [
    (940, 150), (905, 215), (965, 330), (1050, 460), (1120, 555), (1129, 598), (1150, 612),
    (1254, 643), (1366, 632), (1384, 592), (1366, 520), (1310, 418), (1225, 325),
    (1168, 288), (1147, 255), (1156, 218), (1190, 192), (1222, 182), (1222, 150),
]
GRIP_PANEL = [
    (990, 262), (1008, 252), (1100, 285), (1200, 345), (1290, 430), (1345, 500), (1370, 545),
    (1368, 562), (1290, 551), (1205, 530), (1172, 490), (1110, 410), (1048, 335),
]
TRIGGER_OUTLINE = [
    (862, 215), (1000, 215), (1000, 322), (873, 330), (868, 320), (882, 290), (880, 262), (872, 238),
]
# Everything in front of the slanted, slightly hollow muzzle.
MUZZLE_CUT = [
    (-60, 30), (100, 30), (70, 74), (48, 95), (28, 130), (16, 172), (12, 200), (-60, 200),
]
HOUSING_SCREWS = [(538, 131), (929, 97), (1190, 80)]
GRIP_SCREWS = [(1119, 328), (1256, 501)]


def subtract(obj, cutters):
    """Cuts the cutters' shapes out of the object and discards them."""
    for cutter in cutters:
        modifier = obj.modifiers.new("cut", "BOOLEAN")
        modifier.operation = "DIFFERENCE"
        modifier.solver = "EXACT"
        modifier.object = cutter
        apply_modifiers(obj)
        bpy.data.objects.remove(cutter)
    return obj


def screw_wells(points, surface, depth, radius):
    """Cutters for the deep screw holes on both sides."""
    return [
        disc(*FACE(*point), side * surface, radius, depth * 2, 0.01, normal=Vector((0, 0, side)), segments=32)
        for side in (LEFT, RIGHT) for point in points
    ]


def screws(points, height, radius, trace=FACE):
    heads = []
    for side in (LEFT, RIGHT):
        for point in points:
            x, y = trace(*point)
            head = disc(x, y, side * height, radius, 0.12, 0.03, normal=Vector((0, 0, side)), segments=24)
            slot = disc(x, y, side * (height + 0.06), radius * 0.45, 0.1, 0.01, segments=4)
            heads.append(subtract(head, [slot]))
    return heads


def beside(outline, half_width, edge, trace=FACE):
    """A traced plate across the gun's middle."""
    return side_plate(trace, [outline], half_width, edge)


def build_housing():
    shell = beside(HOUSING, HOUSING_HALF, 0.09)
    subtract(shell, screw_wells(HOUSING_SCREWS, HOUSING_HALF, 0.75, 0.33))
    pieces = [beside([(757, 125), (784, 50), (893, 50), (893, 125)], 1.45, 0.05)]
    for index in range(6):
        x = 757 + index * 23
        pieces.append(beside([(x, 125), (x + 9, 100), (x + 30, 38), (x + 43, 42), (x + 14, 125)], 1.55, 0.035))
    finish(recenter(join([*pieces, shell])), "body", SHELL)
    # The line where the two halves meet, along the underside and the back.
    seam = [
        beside([(499, 184), (905, 215), (905, 219.2), (497, 188.2)], 0.025, 0.0),
        beside([(1262, 56), (1285.2, 93), (1259, 151), (1257, 150), (1281, 93), (1260, 60)], 0.025, 0.0),
    ]
    finish(join(seam), "body_seam", HOLE)


def build_barrel():
    length = 760 / PIXELS_PER_CM
    tube = barrel(MIDDLE, 390, BARREL_AXIS, BARREL_RADIUS, length, 0.02)
    rail = beside([(68, 158), (480, 150), (480, 190), (82, 193), (72, 180)], 0.98, 0.05, MIDDLE)
    sight = beside([(66, 100), (84, 56), (94, 46), (116, 46), (126, 51), (186, 73), (186, 100)], 0.42, 0.05, MIDDLE)
    front = plate([MIDDLE.outline(smooth_outline(MUZZLE_CUT, 1))], 3, 6)
    bore = barrel(MIDDLE, 60, BARREL_AXIS, 0.78, 240 / PIXELS_PER_CM, 0.01)
    subtract(tube, [front, bore])
    finish(recenter(join([rail, sight, tube])), "muzzle", ORANGE)
    finish(barrel(MIDDLE, 172, BARREL_AXIS, 0.8, 0.1, 0.01), "muzzle_lens", BLACK)
    small = screws([(106, 61)], 0.4, 0.13, MIDDLE) + screws([(97, 168)], 0.96, 0.13, MIDDLE)
    finish(join(small), "barrel_screws", BLACK)
    # The orange top strip with the rear sight, behind the ridges.
    strip = beside([(918, 90), (945, 51), (1192, 51), (1222, 90)], 1.1, 0.25, MIDDLE)
    notch = beside([(1098, 60), (1106, 46), (1134, 30), (1168, 48), (1172, 60)], 0.75, 0.05, MIDDLE)
    gap = beside([(1080, 10), (1180, 10), (1180, 46), (1080, 46)], 0.2, 0.0, MIDDLE)
    subtract(notch, [gap])
    finish(recenter(join([notch, strip])), "top_strip", ORANGE)


def crossing(outline, y):
    """The left and right walls of an outline at a height."""
    hits = [
        ax + (bx - ax) * (y - ay) / (by - ay)
        for (ax, ay), (bx, by) in zip(outline, outline[1:] + outline[:1]) if (ay > y) != (by > y)
    ]
    return min(hits), max(hits)


def build_rib(index, side):
    """One raised rib of the grip panel, leaning down toward the back and cut
    open where a screw hole passes through it."""
    y = 259 + index * 20.2
    left, right = crossing(GRIP_PANEL, y)
    drop = (right - left) * 0.035
    outline = [(left + 4, y - drop), (right - 4, y + drop), (right + 3, y + drop + 14), (left + 11, y - drop + 14)]
    rib = plate([FACE.outline(outline)], side * GRIP_HALF + 0.055, 0.11, 0.035)
    near = [point for point in GRIP_SCREWS if abs(point[1] - y - 7) < 34]
    return subtract(rib, [
        disc(*FACE(*point), side * GRIP_HALF, 0.36, 1, 0.01, normal=Vector((0, 0, side)), segments=32)
        for point in near
    ])


def build_grip():
    handle = beside(smooth_outline(GRIP, 1), GRIP_HALF, 0.5, MIDDLE)
    subtract(handle, screw_wells(GRIP_SCREWS, GRIP_HALF, 0.75, 0.32))
    ribs = [build_rib(index, side) for side in (LEFT, RIGHT) for index in range(15)]
    shell = join([*ribs, handle])
    finish(recenter(shell), "grip", ORANGE)
    wells = screws(HOUSING_SCREWS, HOUSING_HALF - 0.7, 0.24) + screws(GRIP_SCREWS, GRIP_HALF - 0.7, 0.24)
    finish(join(wells), "screws", BLACK)


def build_trigger():
    trigger = beside(smooth_outline(TRIGGER_OUTLINE, 1), 0.62, 0.1, MIDDLE)
    finish(trigger, "trigger", TRIGGER)


def tube(points, radius):
    """A round cable through photo points."""
    curve = bpy.data.curves.new("tube", "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = 4
    curve.use_fill_caps = True
    spline = curve.splines.new("NURBS")
    spline.points.add(len(points) - 1)
    for point, pixel in zip(spline.points, points):
        point.co = (*at(*MIDDLE(*pixel), 0), 1)
    spline.use_endpoint_u = True
    spline.order_u = 4
    obj = bpy.data.objects.new("tube", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    return bpy.context.object


def build_cable():
    rings = []
    for index in range(7):
        x, y = MIDDLE(1323 + index * 1.2, 628 + index * 8)
        rings.append(disc(x, y, 0, 0.36 - index * 0.015, 0.11, 0.03, normal=Vector((-0.1, 1, 0))))
    cable = tube([(1322, 600), (1328, 660), (1334, 700), (1326, 735), (1322, 775), (1322, 800)], 0.21)
    finish(recenter(join([*rings, cable])), "cable", BLACK)


def main():
    start_empty_scene()
    build_housing()
    build_barrel()
    build_grip()
    build_trigger()
    build_cable()
    export(output_path(), root="gun")


main()
