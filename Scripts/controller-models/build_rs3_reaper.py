"""Builds the Retro Shooter RS3 Reaper light gun and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_rs3_reaper.py \
        -- Sources/OmniEmu/Resources/gun_rs3_reaper.usdz

Outlines are traced from a photo of the gun's left side, in that photo's
pixels; `px` turns them into centimetres. The gun points along -x with its
left side toward the viewer (+z). Object names are the contract with
`ControllerModelDescriptor.rs3Reaper`. The moulded logos are left off.
"""

import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, at, bevel, disc, export, finish, join, output_path, slab,
    start_empty_scene,
)

SHELL = ("shell", (0.72, 0.16, 0.45), 0.5)
SHELL_DARK = ("shell_dark", (0.5, 0.1, 0.31), 0.6)
CONTROL = ("control", (0.85, 0.83, 0.78), 0.45)
MUZZLE = ("muzzle", (0.95, 0.2, 0.04), 0.5)
BLACK = ("black", (0.015, 0.015, 0.018), 0.4)
WINDOW = ("window", (0.35, 0.38, 0.42), 0.25)

PIXELS_PER_CM = 57
ORIGIN = (770, 560)
SIDES = ((1, "left"), (-1, "right"))

SLIDE_HALF = 1.75
FRONT_HALF = 1.55
FRAME_HALF = 1.42
GRIP_HALF = 1.5


def px(x, y):
    return ((x - ORIGIN[0]) / PIXELS_PER_CM, (ORIGIN[1] - y) / PIXELS_PER_CM)


def cm(pixels):
    return pixels / PIXELS_PER_CM


def plate(outlines, half_width, edge, center_z=0.0, segments=4):
    """Extrudes traced outlines (the first one solid, the rest holes) to
    `half_width` on both sides of `center_z`, with rounded edges."""
    curve = bpy.data.curves.new("plate", "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    for outline in outlines:
        spline = curve.splines.new("POLY")
        spline.points.add(len(outline) - 1)
        for point, pixel in zip(spline.points, outline):
            point.co = (*px(*pixel), 0, 1)
        spline.use_cyclic_u = True
    curve.extrude = half_width - edge
    curve.bevel_depth = edge
    curve.bevel_resolution = segments
    curve.offset = -edge
    obj = bpy.data.objects.new("plate", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    obj.matrix_world = Matrix.Translation(at(0, 0, center_z)) @ MODEL_TO_BLENDER
    return obj


def recenter(obj):
    """Moves the origin to the middle, where highlighting and presses pivot."""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
    return obj


def smooth_outline(points, rounds=2):
    """Chaikin corner cutting: turns a coarse trace into a flowing curve."""
    for _ in range(rounds):
        cut = []
        for (ax, ay), (bx, by) in zip(points, points[1:] + points[:1]):
            cut.append((ax * 0.75 + bx * 0.25, ay * 0.75 + by * 0.25))
            cut.append((ax * 0.25 + bx * 0.75, ay * 0.25 + by * 0.75))
        points = cut
    return points


def extrude_section(section, start, end, edge):
    """Extrudes a (z, y) cross-section in cm from pixel x `start` to `end`."""
    x0, x1 = px(start, 0)[0], px(end, 0)[0]
    count = len(section)
    vertices = [at(x, y, z) for x in (x0, x1) for z, y in section]
    faces = [tuple(range(count)), tuple(range(2 * count - 1, count - 1, -1))]
    faces += [(i, i + count, (i + 1) % count + count, (i + 1) % count) for i in range(count)]
    mesh = bpy.data.meshes.new("section")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("section", mesh)
    bpy.context.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    bevel(obj, edge)
    return obj


def slide_section(half, shoulder, top, arch):
    """Flat-sided slide profile closed by an elliptical arch on top."""
    bottom, shoulder, top = (px(0, value)[1] for value in (372, shoulder, top))
    points = [(-half, bottom), (half, bottom), (half, shoulder)]
    for step in range(17):
        angle = math.pi * step / 16
        points.append((arch * math.cos(angle), shoulder + 0.08 + (top - shoulder - 0.08) * math.sin(angle)))
    points.append((-half, shoulder))
    return points


def side_disc(x, y, side, surface, radius, height, edge):
    cx, cy = px(x, y)
    return disc(cx, cy, side * surface, radius, height, edge, normal=Vector((0, 0, side)))


def barrel_x(x, y, radius, start_z=0.0, length=1.0, edge=0.05):
    cx, cy = px(x, y)
    return disc(cx, cy, start_z, radius, length, edge, normal=Vector((1, 0, 0)), segments=64)


def build_slide():
    finish(recenter(join([
        extrude_section(slide_section(1.38, 240, 206, 1.25), 105, 225, 0.06),
        extrude_section(slide_section(SLIDE_HALF, 240, 212, 1.3), 212, 925, 0.08),
        extrude_section(slide_section(SLIDE_HALF, 226, 183, 1.35), 918, 1352, 0.12),
        plate([[(150, 215), (160, 184), (182, 176), (194, 186), (200, 215)]], 0.15, 0.03),
        plate([[(1180, 192), (1212, 146), (1230, 142), (1244, 192)]], 0.24, 0.03, 0.5),
        plate([[(1180, 192), (1212, 146), (1230, 142), (1244, 192)]], 0.24, 0.03, -0.5),
    ])), "slide", SHELL)
    vents = []
    for side, _ in SIDES:
        for index in range(9):
            x = 962 + index * 27
            vents.append(plate(
                [[(x - 9, 260), (x + 5, 260), (x + 17, 352), (x + 3, 352)]],
                0.03, 0.01, side * SLIDE_HALF,
            ))
    finish(join(vents), "slide_vents", SHELL_DARK)


def build_muzzle():
    finish(barrel_x(88, 288, 0.98, length=cm(50), edge=0.1), "muzzle", MUZZLE)
    finish(barrel_x(64, 288, 0.72, length=0.08, edge=0.02), "muzzle_bore", BLACK)
    finish(barrel_x(62, 288, 0.32, length=0.12, edge=0.03), "muzzle_lens", WINDOW)


FRONT_BLOCK = [
    (110, 390), (895, 372), (765, 522), (690, 662), (168, 672), (150, 640),
    (140, 549), (560, 549), (560, 455), (115, 455),
]
REAR_BLOCK = [
    (740, 374), (1365, 370), (1372, 405), (1400, 440), (1437, 447), (1437, 478),
    (1395, 485), (1330, 530), (1180, 660), (1095, 715), (1050, 696), (790, 692),
    (755, 675), (738, 640), (735, 560), (740, 500),
]
TRIGGER_GUARD = [
    (850, 527), (985, 525), (1025, 548), (1041, 595), (1025, 640), (985, 661),
    (850, 661), (805, 637), (787, 595), (805, 550),
]
GRIP = [
    (1088, 425), (1250, 422), (1368, 428), (1402, 455), (1392, 487), (1352, 512),
    (1328, 552), (1326, 602), (1350, 665), (1400, 760), (1440, 860), (1470, 960),
    (1480, 1040), (1472, 1104), (1376, 1104), (1350, 1086), (1200, 1082),
    (1164, 1056), (1160, 1010), (1086, 745), (1072, 640), (1080, 520),
]
GRIP_PANEL = [
    (1105, 440), (1355, 445), (1375, 465), (1310, 535), (1310, 610), (1380, 760),
    (1425, 880), (1452, 990), (1455, 1075), (1250, 1070), (1140, 700), (1110, 590),
]


# Right side only.
GRIP_SCREWS = [(1253, 945), (1430, 1030)]


def build_frame():
    finish(recenter(join([
        plate([REAR_BLOCK, smooth_outline(TRIGGER_GUARD)], FRAME_HALF, 0.16),
        plate([FRONT_BLOCK], FRONT_HALF, 0.14),
        plate([smooth_outline([
            (1335, 268), (1395, 258), (1432, 262), (1448, 292), (1436, 322), (1382, 368), (1335, 372),
        ], 1), smooth_outline([(1394, 280), (1424, 280), (1424, 309), (1394, 309)])], 0.32, 0.06),
        plate([[
            (205, 668), (520, 664), (516, 712), (470, 714), (462, 700), (432, 700), (424, 716),
            (396, 716), (388, 701), (366, 701), (358, 717), (330, 717), (322, 702), (308, 702),
            (300, 719), (274, 719), (266, 703), (250, 703), (242, 720), (207, 720),
        ]], 1.0, 0.05),
    ])), "frame", SHELL)
    finish(recenter(plate([smooth_outline(GRIP)], GRIP_HALF, 0.5, segments=8)), "grip", SHELL)
    build_grip_texture()
    build_torch()


def inside(point, polygon):
    x, y = point
    result = False
    for (ax, ay), (bx, by) in zip(polygon, polygon[1:] + polygon[:1]):
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
            result = not result
    return result


def build_grip_texture():
    """Raised honeycomb tiles, leaving the thumb scoop and button clear."""
    radius = 17
    tiles = []
    for row in range(48):
        for column in range(16):
            x = 1090 + column * radius * 3 + (radius * 1.5 if row % 2 else 0)
            y = 430 + row * radius * math.sqrt(3) / 2
            corners = [
                (x + radius * 1.12 * math.cos(math.radians(60 * k)), y + radius * 1.12 * math.sin(math.radians(60 * k)))
                for k in range(6)
            ]
            in_scoop = ((x - 1275) / 105) ** 2 + ((y - 590) / 95) ** 2 < 1
            near_button = math.hypot(x - 1165, y - 668) < 58
            if in_scoop or near_button or not all(inside(c, GRIP_PANEL) for c in corners):
                continue
            hexagon = [
                (x + radius * 0.9 * math.cos(math.radians(60 * k)), y + radius * 0.9 * math.sin(math.radians(60 * k)))
                for k in range(6)
            ]
            near_screw = any(math.hypot(x - sx, y - sy) < 34 for sx, sy in GRIP_SCREWS)
            for side, _ in SIDES:
                if side < 0 and near_screw:
                    continue
                tiles.append(plate([hexagon], 0.05, 0.02, side * GRIP_HALF, segments=1))
    finish(join(tiles), "grip_texture", SHELL)


def build_torch():
    """The moulded torch under the slide, with the LED band above it."""
    finish(join([
        barrel_x(330, 502, 1.02, length=cm(470), edge=0.05),
        barrel_x(168, 502, 1.12, length=cm(64), edge=0.05),
        barrel_x(114, 505, 1.38, length=cm(50), edge=0.12),
    ]), "torch", SHELL)
    finish(barrel_x(88, 505, 1.12, length=0.06, edge=0.02), "torch_lens", SHELL_DARK)
    for side, suffix in SIDES:
        for index, x in enumerate((163, 239, 315, 391, 469)):
            window = plate(
                [[(x - 28, 405), (x + 18, 405), (x + 29, 431), (x - 17, 431)]],
                0.05, 0.015, side * FRONT_HALF,
            )
            # LED 1 sits nearest the grip.
            finish(recenter(window), f"led_{suffix}_{5 - index}", WINDOW)


def build_controls():
    for name, x, y in (("barrel_front", 258, 600), ("barrel_rear", 412, 597)):
        finish(side_disc(x, y, 1, FRONT_HALF, 0.68, 0.06, 0.02), f"ring_{name}", SHELL_DARK)
        finish(side_disc(x, y, 1, FRONT_HALF, 0.57, 0.5, 0.1), name, CONTROL)
    finish(side_disc(590, 492, 1, FRONT_HALF, 1.12, 0.24, 0.08), "ring_thumb_pad", SHELL_DARK)
    pad = side_disc(590, 492, 1, FRONT_HALF + 0.15, 0.76, 0.5, 0.14)
    finish(pad, "thumb_pad", CONTROL)
    finish(side_disc(573, 473, -1, FRONT_HALF, 1.12, 0.12, 0.05), "medallion", SHELL_DARK)
    for side, suffix in SIDES:
        finish(side_disc(1165, 668, side, GRIP_HALF, 0.57, 0.56, 0.1), f"grip_button_{suffix}", CONTROL)
        cx, cy = px(1165, 668)
        dimple = disc(cx, cy, side * (GRIP_HALF + 0.285), 0.33, 0.02, 0.005, normal=Vector((0, 0, side)))
        finish(dimple, f"dimple_grip_button_{suffix}", WINDOW, bpy.data.objects[f"grip_button_{suffix}"])
    trigger = plate([smooth_outline([
        (925, 520), (1045, 530), (1050, 650), (1000, 668), (925, 668), (952, 640), (968, 595), (955, 550),
    ], 1)], 0.6, 0.1)
    finish(recenter(trigger), "trigger", CONTROL)
    magazine = plate([[(1192, 1060), (1366, 1066), (1362, 1108), (1226, 1106), (1192, 1088)]], 1.12, 0.08)
    finish(recenter(magazine), "magazine", CONTROL)
    build_switches()


def build_switches():
    pill = [
        (308 + end * 38 + 23 * math.cos(math.radians(angle)), 580 + 23 * math.sin(math.radians(angle)))
        for end, start in ((1, -90), (-1, 90)) for angle in range(start, start + 181, 15)
    ]
    ridges = [slab(*px(308 + k * 11, 580), -FRONT_HALF - 0.2, (0.07, 0.55, 0.1), 0.02) for k in range(-3, 4)]
    finish(join([*ridges, plate([pill], 0.2, 0.06, -FRONT_HALF)]), "side_switch", CONTROL)
    x, y = px(570, 666)
    dip = finish(slab(x, y, 0.1, (cm(80), 0.16, 0.42), 0.02), "dip_switch", BLACK)
    pips = [slab(x + (k - 2.5) * 0.21, y - 0.09, 0.04, (0.09, 0.06, 0.12), 0.01) for k in range(6)]
    finish(join(pips), "dip_switch_pips", CONTROL, dip)


def build_fittings():
    slide = [(403, 273), (705, 268), (1157, 232)]
    frame = [(1152, 398), (1290, 394)]
    screws = [side_disc(x, y, side, SLIDE_HALF, 0.3, 0.05, 0.02) for side, _ in SIDES for x, y in slide]
    screws += [side_disc(x, y, side, FRAME_HALF, 0.26, 0.06, 0.02) for side, _ in SIDES for x, y in frame]
    screws += [side_disc(x, y, -1, half, 0.28, 0.08, 0.02) for x, y, half in (
        (344, 645, FRONT_HALF), (762, 640, FRAME_HALF), *((x, y, GRIP_HALF) for x, y in GRIP_SCREWS),
    )]
    finish(join(screws), "screws", BLACK)
    x, y = px(1418, 1120)
    cable = [
        disc(x + step * 0.03, y - step * 0.32, 0, 0.42 - step * 0.02, 0.26, 0.05, normal=Vector((0, 1, 0)))
        for step in range(5)
    ]
    finish(join(cable), "cable", BLACK)


def main():
    start_empty_scene()
    build_slide()
    build_muzzle()
    build_frame()
    build_controls()
    build_fittings()
    export(output_path(), root="gun")


main()
