"""Builds the Sega Menacer of the Genesis, with its stock and binocular
sight attached, and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_menacer.py \
        -- Sources/OmniEmu/Resources/gun_menacer.usdz

Outlines are traced from a photo of the gun's left side, in that photo's
pixels; `PX` turns them into centimetres. The gun points along -x with its
left side toward the viewer (+z). Three unmarked buttons sit in the finger
grooves on the front of the front grip: A at the top, B below it, C (pause)
at the bottom. The moulded names are left off.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import LEFT, RIGHT, barrel, side_button, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    apply_modifiers, at, bevel, disc, export, finish, join, output_path, start_empty_scene,
)
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from sonykit import smooth_union  # noqa: E402
from tracekit import Trace, box, recenter, region, rounded, settle  # noqa: E402

SHELL = ("shell", (0.2, 0.2, 0.2), 0.5)
DARK = ("dark", (0.05, 0.056, 0.064), 0.45)
SCOPE = ("scope", (0.68, 0.67, 0.6), 0.45)
MUZZLE = ("muzzle", (0.9, 0.07, 0.025), 0.4)
CONTROL = ("control", (0.13, 0.13, 0.135), 0.4)
BLACK = ("black", (0.01, 0.01, 0.012), 0.35)
LENS = ("lens", (0.03, 0.008, 0.01), 0.15)

# The gun with its stock is about 49 cm long.
PX = Trace((780, 540), 30)

AXIS = 450
TUBE = 2.35
SLEEVE = 3.38
GRIP_HALF = 1.45


def loft(rings, edge):
    """Joins cross-sections into a solid. A ring lists the left half of a
    section from top to bottom as (pixel x, pixel y, half width in cm)."""
    count = 2 * len(rings[0])
    vertices = []
    for ring in rings:
        points = [(*PX(x, y), half) for x, y, half in ring]
        vertices += [at(*p) for p in points] + [at(x, y, -z) for x, y, z in reversed(points)]
    faces = [tuple(range(count)), tuple(range(len(vertices) - 1, len(vertices) - count - 1, -1))]
    for start in range(0, len(vertices) - count, count):
        for n in range(count):
            after = (n + 1) % count
            faces.append((start + n, start + n + count, start + after + count, start + after))
    mesh = bpy.data.meshes.new("loft")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("loft", mesh)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    bevel(obj, edge)
    return obj


def carve(obj, cutter):
    """Cuts one solid out of another."""
    modifier = obj.modifiers.new("carve", "BOOLEAN")
    modifier.operation = "DIFFERENCE"
    modifier.solver = "EXACT"
    modifier.object = cutter
    apply_modifiers(obj)
    bpy.data.objects.remove(cutter)
    return obj


def clip(obj, outline, half_width=6.0):
    """Keeps only what lies within a side outline."""
    cutter = side_plate(PX, [outline], half_width, 0.01)
    modifier = obj.modifiers.new("clip", "BOOLEAN")
    modifier.operation = "INTERSECT"
    modifier.solver = "EXACT"
    modifier.object = cutter
    apply_modifiers(obj)
    bpy.data.objects.remove(cutter)
    return obj


def tube(sections, edge=0.05, steps=14):
    """A round tube along the gun. A section is (pixel x at the top, pixel x
    at the bottom, pixel y of the axis, radius in cm)."""
    rings = []
    for top, bottom, axis, radius in sections:
        ring = []
        for step in range(steps):
            angle = math.pi * (step + 0.5) / steps
            down = (1 - math.cos(angle)) / 2
            ring.append((
                top + (bottom - top) * down, axis - radius * PX.scale * math.cos(angle), radius * math.sin(angle),
            ))
        rings.append(ring)
    return loft(rings, edge)


def build_pistol():
    outer = np.array(PX.outline(smooth_outline([
        (150, 470), (158, 548), (175, 562), (187, 577), (200, 586), (206, 602), (224, 624), (240, 635),
        (246, 651), (260, 667), (276, 677), (287, 692), (291, 706), (305, 722), (320, 735), (328, 753),
        (348, 778), (400, 797), (560, 844), (630, 865), (692, 850), (720, 812), (715, 758), (657, 594),
        (655, 562), (668, 530), (700, 470),
    ], 2)))
    hole = np.array(PX.outline(smooth_outline([
        (320, 545), (344, 532), (490, 532), (506, 560), (512, 596), (531, 617), (537, 647), (556, 670),
        (561, 695), (580, 716), (587, 750), (574, 779), (550, 782), (434, 749), (324, 578),
    ], 2)))
    _, axis = PX(0, AXIS)
    front, housing, rear = (PX(x, 0)[0] for x in (88, 168, 802))
    groove = PX(133, 0)[0]

    def solid(x, y, z):
        away = np.hypot(y - axis, z)
        loop = subtract(
            intersect(region(outer, x, y), np.abs(z) - GRIP_HALF, 0.85), region(hole, x, y), 0.6,
        )
        pipe = intersect(away - TUBE, np.maximum(front - x, x - rear), 0.08)
        body = smooth_union(pipe, loop, 0.9)
        cup = intersect(away - 3.3, np.maximum(front - x, x - housing), 0.12)
        body = smooth_union(body, cup, 0.7)
        return subtract(body, intersect(np.abs(x - groove) - 0.05, 3.15 - away))

    (left, _), (right, _) = PX(84, 0), PX(806, 0)
    low, high = (left, PX(0, 872)[1], -3.5), (right, PX(0, 345)[1], 3.5)
    settle(finish(mesh_field(solid, low, high, 0.09, 21_000), "body", SHELL))


def build_sleeve():
    """The cover over the front of the barrel with the sights on it."""
    sleeve = clip(barrel(PX, 235, AXIS, SLEEVE, PX.length(290), 0.05), rounded([
        (80, 330), (377, 330), (377, 366), (350, 368), (318, 392), (268, 449), (80, 449),
    ], (0, 0, 8, 8, 20, 4, 0)))
    rail = side_plate(PX, [[
        (100, 356), (100, 326), (117, 323), (122, 316), (148, 317), (156, 324), (254, 324), (279, 356),
    ]], 0.95, 0.06)
    fin = side_plate(PX, [rounded([(530, 384), (592, 308), (614, 305), (634, 368), (634, 384)], 4)], 0.85, 0.08)
    settle(finish(recenter(join([rail, fin, sleeve])), "sleeve", SHELL))
    x, y = PX(104, 336)
    finish(disc(x, y, 0, 0.42, 0.4, 0.02, normal=Vector((1, 0, 0)), segments=4), "sight_window", BLACK)


def build_muzzle():
    ring = barrel(PX, 70, AXIS, 2.55, PX.length(50), 0.3)
    carve(ring, barrel(PX, 50, AXIS, 2.05, 1.4, 0.02))
    finish(recenter(ring), "muzzle", MUZZLE)
    finish(barrel(PX, 68, AXIS, 2.07, 0.12, 0.02), "muzzle_lens", LENS)


def build_stock():
    outline = rounded([
        (800, 450), (944, 458), (962, 466), (1112, 620), (1332, 684), (1500, 592), (1511, 595), (1525, 633),
        (1520, 645), (1470, 686), (1412, 760), (1388, 840), (1388, 944), (1407, 1034), (1400, 1049), (1360, 1064),
        (1337, 1046), (1264, 868), (944, 781), (822, 556), (790, 530),
    ], (0, 8, 8, 8, 8, 8, 5, 6, 8, 40, 40, 40, 40, 6, 6, 6, 8, 10, 10, 24, 0))
    window = rounded([(950, 640), (964, 634), (1312, 728), (1284, 815), (1004, 739)], 5)
    skeleton = side_plate(PX, [outline, window], 1.35, 0.22)
    for side in (LEFT, RIGHT):
        carve(skeleton, side_plate(PX, [rounded([
            (910, 562), (990, 556), (1100, 664), (960, 628), (948, 648), (1000, 742), (990, 742), (908, 578),
        ], 5)], 0.3, 0.04, side * 1.4))
    collar = clip(barrel(PX, 706, AXIS, 2.52, PX.length(230), 0.03), [
        (592, 446), (822, 446), (822, 540), (672, 540), (660, 488), (598, 461),
    ])
    tail = clip(barrel(PX, 880, AXIS, 2.5, PX.length(150), 0.05), [
        (815, 451), (944, 460), (962, 526), (815, 526),
    ])
    settle(finish(recenter(join([collar, tail, skeleton])), "stock", DARK))


def build_sight_mount():
    outline = rounded([
        (614, 304), (634, 372), (870, 374), (933, 295), (944, 276), (932, 241), (705, 243), (692, 262), (583, 260),
        (574, 248), (500, 248), (478, 272), (436, 272), (436, 309), (606, 314),
    ], 3)
    holes = [
        rounded([(742, 276), (787, 341), (700, 341)], 9), rounded([(782, 265), (872, 265), (825, 335)], 9),
    ]
    bracket = side_plate(PX, [outline, *holes], 0.62, 0.08)
    saddle = clip(barrel(PX, 720, AXIS, 2.6, PX.length(310), 0.03), [
        (582, 418), (617, 376), (633, 366), (873, 366), (806, 430), (586, 427),
    ])
    shoes = side_plate(PX, [rounded([(632, 356), (876, 356), (862, 384), (632, 384)], 3)], 1.1, 0.12)
    settle(finish(recenter(join([saddle, shoes, bracket])), "sight_mount", DARK))
    post = side_plate(PX, [[(332, 203), (369, 203), (419, 292), (436, 292), (436, 309), (358, 309), (353, 300)]], 0.36, 0.06)
    cross = side_plate(PX, [rounded([(321, 191), (371, 191), (371, 206), (321, 206)], 3)], 0.75, 0.05)
    foot = barrel(PX, 397, 290, 0.6, PX.length(86), 0.05)
    finish(recenter(join([post, cross, foot])), "sight_post", BLACK)


def build_scopes():
    tubes, cups, strips, lenses = [], [], [], []
    axis = 205
    for side in (LEFT, RIGHT):
        shell = tube([
            (722, 680, axis, 2.1), (958, 928, axis + 2, 1.86), (962, 932, axis + 2, 1.8),
            (1024, 998, axis + 3, 1.7), (1028, 1002, axis + 3, 1.64), (1072, 1070, axis + 4, 1.52),
        ])
        carve(shell, tube([(690, 640, axis, 1.92), (800, 800, axis, 1.85)]))
        lens = barrel(PX, 798, axis, 1.88, 0.1, 0.02)
        cup = tube([
            (1066, 1066, axis + 4, 1.58), (1106, 1106, axis + 4, 1.5), (1128, 1128, axis + 4, 1.72),
            (1143, 1143, axis + 4, 2.02), (1149, 1149, axis + 4, 2.02), (1149.5, 1149.5, axis + 4, 1.7),
            (1130, 1130, axis + 4, 1.4),
        ], 0.02)
        strip = side_plate(PX, [box(822, axis - 14, 88, 12, 8)], 0.2, 0.06, side * 1.86)
        for piece, group in ((shell, tubes), (lens, lenses), (cup, cups), (strip, strips)):
            piece.matrix_world = Matrix.Translation(at(0, 0, side * 2.15)) @ piece.matrix_world
            group.append(piece)
    finish(recenter(join([*strips, *tubes])), "scopes", SCOPE)
    finish(recenter(join(cups)), "eyecups", BLACK)
    finish(recenter(join(lenses)), "scope_lenses", LENS)


def build_controls():
    trigger = side_plate(PX, [smooth_outline([
        (477, 534), (486, 548), (495, 566), (498, 590), (511, 590), (530, 580), (530, 534),
    ], 1)], 0.5, 0.1)
    finish(trigger, "trigger", MUZZLE)
    outward = Vector((-0.79, -0.62, 0))
    for name, x, y in (("button_a", 197, 587), ("button_b", 236, 636), ("button_c", 317, 734)):
        cx, cy = PX(x, y)
        finish(disc(cx, cy, 0, 0.52, 0.62, 0.14, normal=outward), name, CONTROL)


def build_screws():
    holes = [side_button(PX, x, y, side, half, 0.21, 0.02, 0.01) for side in (LEFT, RIGHT) for x, y, half in (
        (372, 743, GRIP_HALF - 0.02), (573, 558, GRIP_HALF), (640, 787, GRIP_HALF),
        (162, 340, 0.95), (590, 352, 0.85), (460, 287, 0.62), (660, 350, 0.62), (905, 268, 0.62),
        (855, 475, 2.38), (1104, 640, 1.35), (972, 751, 1.35), (1342, 783, 1.35), (1487, 630, 1.35), (1376, 1021, 1.35),
    )]
    finish(join(holes), "screws", BLACK)


def main():
    start_empty_scene()
    build_pistol()
    build_sleeve()
    build_muzzle()
    build_stock()
    build_sight_mount()
    build_scopes()
    build_controls()
    build_screws()
    export(output_path(), root="gun")


main()
