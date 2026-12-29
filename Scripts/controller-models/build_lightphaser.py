"""Builds the Sega Light Phaser of the Master System and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_lightphaser.py \
        -- Sources/OmniEmu/Resources/gun_lightphaser.usdz

Outlines are traced from a photo of the gun's left side, in that photo's
pixels; `PX` turns them into centimetres. The shapes of the cross-sections
come from a three-quarter photo of the right side. The gun points along -x
with its left side toward the viewer (+z). The printed names are left off.
"""

import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import LEFT, RIGHT, side_button, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    apply_modifiers, at, bevel, export, finish, join, output_path, start_empty_scene,
)
from segakit import build_cable  # noqa: E402
from tracekit import Trace, box, plate, recenter, rounded, settle  # noqa: E402

SHELL = ("shell", (0.062, 0.063, 0.068), 0.45)
SHELL_DARK = ("shell_dark", (0.03, 0.03, 0.033), 0.5)
CONTROL = ("control", (0.085, 0.086, 0.092), 0.35)
LABEL = ("label", (0.006, 0.006, 0.007), 0.2)
STRIPE = ("stripe", (0.3, 0.035, 0.03), 0.4)
OUTLINE = ("outline", (0.16, 0.16, 0.17), 0.4)
BLACK = ("black", (0.004, 0.004, 0.005), 0.8)

# The gun is about 36 cm long.
PX = Trace((770, 540), 39)

BODY_HALF = 1.75
GRIP_HALF = 1.32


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


def barrel_ring(x, top, shoulder, waist, bottom):
    return [
        (x, top, 0.72), (x, shoulder, 1.42),
        (x, waist, 1.42), (x, bottom, 0.62),
    ]


def build_body():
    barrel_part = loft([
        barrel_ring(212, 286, 303, 382, 408),
        barrel_ring(1092, 249, 283, 358, 402),
    ], 0.05)
    rear = loft([
        [(1080, 249, 0.72), (1080, 284, 1.42), (1062, 358, 1.42), (1062, 408, 0.62)],
        [(1135, 249, 0.95), (1135, 300, BODY_HALF), (1135, 378, BODY_HALF), (1100, 412, 1.35)],
        [(1405, 249, 0.95), (1430, 296, BODY_HALF), (1430, 378, BODY_HALF), (1392, 440, 1.2)],
        [(1440, 270, 0.85), (1472, 310, 1.45), (1475, 365, 1.45), (1452, 397, 1.1)],
    ], 0.06)
    wedge = side_plate(PX, [[
        (440, 395), (460, 419), (815, 468), (835, 474), (985, 486), (1000, 395),
    ]], 0.98, 0.06)
    neck = side_plate(PX, [rounded([
        (560, 398), (1075, 398), (1085, 560), (985, 560), (962, 470), (955, 420), (900, 413), (560, 409),
    ], 14)], 1.2, 0.05)
    grip = side_plate(PX, [rounded([
        (978, 402), (1090, 402), (1184, 880), (1186, 912), (1050, 918), (1032, 896), (984, 600), (972, 480),
    ], 9)], GRIP_HALF - 0.06, 0.2)
    heel = side_plate(PX, [rounded([
        (1062, 402), (1385, 402), (1380, 440), (1232, 498), (1212, 524), (1212, 565),
        (1284, 888), (1278, 903), (1190, 907),
    ], (0, 0, 0, 12, 14, 14, 8, 6, 4))], GRIP_HALF, 0.12)
    panel = side_plate(PX, [rounded([
        (1100, 426), (1365, 423), (1224, 488), (1203, 520), (1203, 566), (1272, 884), (1200, 890), (1102, 452),
    ], 10)], GRIP_HALF + 0.12, 0.08)
    rear_sight = side_plate(PX, [[(1346, 252), (1362, 234), (1393, 234), (1408, 254)]], 0.5, 0.05)
    ledge = side_plate(PX, [rounded([(252, 394), (266, 394), (276, 412), (262, 412)], 3)], 0.72, 0.03)
    ridge = side_plate(PX, [box(918, 319, 170, 18, 17)], 1.68, 0.3)
    settle(finish(recenter(join([rear_sight, ledge, ridge, wedge, neck, grip, heel, panel, rear, barrel_part])), "body", SHELL))
    build_grip_ribs()


def build_grip_ribs():
    ribs = []
    for index in range(35):
        y = 560 + index * 9
        front = 979 + (y - 560) * 0.158
        back = 1086 + (y - 560) * 0.186
        ribs.append(side_plate(PX, [[(front, y - 3), (back, y - 3), (back + 1, y + 3), (front + 1, y + 3)]], GRIP_HALF + 0.03, 0.04))
    finish(recenter(join(ribs)), "grip_ribs", SHELL)


def build_muzzle():
    tip = loft([
        [(74, 293, 0.72), (62, 306, 1.38), (100, 379, 1.38), (134, 408, 0.62)],
        barrel_ring(210, 286, 303, 382, 408),
    ], 0.04)
    # The rectangular mouth lies in the slanted front.
    carve(tip, side_plate(PX, [[(40, 309), (180, 309), (180, 376), (74, 376)]], 1.14, 0.02))
    finish(recenter(tip), "muzzle", SHELL)
    finish(side_plate(PX, [[(168, 306), (178, 306), (178, 379), (168, 379)]], 1.2, 0.02), "muzzle_lens", BLACK)
    sight = side_plate(PX, [smooth_outline([
        (92, 296), (100, 290), (178, 243), (200, 235), (216, 240), (223, 256), (222, 290), (160, 300),
    ], 2)], 0.3, 0.06)
    finish(sight, "front_sight", SHELL)
    pins = [side_button(PX, 172, 270, side, 0.3, 0.3, 0.08) for side in (LEFT, RIGHT)]
    finish(recenter(join(pins)), "front_sight_pins", CONTROL)


def build_trigger():
    trigger = side_plate(PX, [smooth_outline([
        (842, 470), (846, 480), (872, 487), (905, 493), (926, 510), (933, 535), (928, 560), (922, 585),
        (926, 592), (950, 599), (978, 606), (1000, 604), (992, 470),
    ], 1)], 0.62, 0.09)
    finish(trigger, "trigger", CONTROL)
    finish(side_plate(PX, [[(814, 462), (838, 465), (838, 474), (816, 471)]], 0.5, 0.02), "trigger_slot", BLACK)


def side_sheet(outline, side, surface, thickness=0.03, edge=0.008):
    """A thin traced sheet lying on a side wall."""
    outward = surface + thickness if side > 0 else -surface
    return recenter(plate([PX.outline(outline)], outward, thickness, edge))


def build_details():
    labels, stripes, frames, vents = [], [], [], []
    for side in (LEFT, RIGHT):
        labels.append(side_sheet([(1141, 311), (1445, 312), (1445, 372), (1141, 374)], side, BODY_HALF))
        frames.append(side_sheet([(1141, 309), (1445, 310), (1445, 312), (1141, 311)], side, BODY_HALF, 0.05))
        stripes.append(side_sheet([(1149, 350), (1380, 349), (1360, 341), (1394, 350), (1394, 352), (1149, 352)], side, BODY_HALF + 0.03, 0.015, 0.004))
        for index in range(56):
            x = 1150 + index * 5.2
            stripes.append(side_sheet([(x, 357), (x + 2.6, 357), (x + 2.6, 368), (x, 368)], side, BODY_HALF + 0.03, 0.012, 0.003))
        for index in range(5):
            x = 1312 + index * 20
            vents.append(side_sheet([(x, 278), (x + 6, 278), (x + 11, 292), (x + 5, 292)], side, 1.42, 0.24, 0.02))
    finish(join(labels), "labels", LABEL)
    finish(join(frames), "label_frames", OUTLINE)
    finish(join(stripes), "label_stripes", STRIPE)
    finish(join(vents), "vents", BLACK)
    screws = [side_button(PX, x, y, LEFT, half, 0.24, 0.04, 0.02) for x, y, half in (
        (245, 376, 1.38), (761, 424, 0.98), (1109, 867, GRIP_HALF + 0.02), (1238, 835, GRIP_HALF + 0.12),
    )]
    finish(join(screws), "screws", SHELL_DARK)
    x, y = PX(1232, 903)
    build_cable(x, y, 0, SHELL_DARK, direction=(0, -1, 0), radius=0.3, ribs=17, length=0.8)


def main():
    start_empty_scene()
    build_body()
    build_muzzle()
    build_trigger()
    build_details()
    export(output_path(), root="gun")


main()
