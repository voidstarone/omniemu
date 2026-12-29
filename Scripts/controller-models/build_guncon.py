"""Builds the Namco GunCon (G-Con 45, NPC-103) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_guncon.py \
        -- Sources/OmniEmu/Resources/gun_guncon.usdz

The grey western gun. Outlines are in the pixels of a photo of its right
side, mirrored and scaled to 1800 pixels wide; widths come from a
three-quarter photo of the left side. The gun points along -x with its left
side toward the viewer (+z). The clickable parts are `trigger`, `button_a`
(left) and `button_b` (right). The moulded logos are left off.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import LEFT, RIGHT, barrel, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, at, disc, ellipsoid, export, finish, join, output_path, start_empty_scene,
)
from partskit import part_tree  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smoothstep  # noqa: E402
from tracekit import Trace, arc, recenter, region, rounded, settle  # noqa: E402

SHELL = ("shell", (0.4, 0.4, 0.425), 0.5)
PANEL = ("panel", (0.35, 0.35, 0.375), 0.7)
SEAM = ("seam", (0.13, 0.13, 0.145), 0.7)
BLACK = ("black", (0.015, 0.015, 0.018), 0.45)
TRIGGER = ("trigger_plastic", (0.045, 0.045, 0.05), 0.4)
RED = ("button_red", (0.72, 0.01, 0.025), 0.25)

px = Trace((900, 640), 78)
BOTH = (LEFT, RIGHT)

SLIDE_HALF = 1.45
SLIDE_FRONT_HALF = 1.34
FRAME_HALF = 1.32
GRIP_HALF = 1.52
POD_HALF = 1.95


def hull(outline, half, edge, section=None, holes=(), pockets=(), chamfer=0.0, narrow=None, grow=0.0,
         trim=None, triangles=5_000, cell=0.045):
    """A moulded part: the traced side view, `half` a width either side of the
    middle and rounded by `edge`. `section` is an outline in (z, y) centimetres
    that trims it as seen from the front, and `pockets` are (outline, half)
    areas sunk to a smaller width. `narrow` tells how much thinner the part is
    at a height. `grow` swells it and `trim` keeps one area of the side view."""
    side = np.asarray(px.outline(outline))

    def field(x, y, z):
        wall = region(side, x, y) - grow
        for hole in holes:
            wall = np.maximum(wall, -region(px.outline(hole), x, y))
        depth = np.abs(z) - half - grow
        if narrow:
            depth = depth + narrow(y)
        if section:
            depth = np.maximum(depth, polygon_distance(np.asarray(section), z, y))
        solid = intersect(wall, depth, edge)
        if chamfer:
            solid = np.maximum(solid, (wall + depth + chamfer) * math.sqrt(0.5))
        for pocket, floor in pockets:
            solid = np.maximum(solid, -np.maximum(region(px.outline(pocket), x, y), floor - np.abs(z)))
        if trim:
            solid = intersect(solid, region(px.outline(trim), x, y), 0.03)
        return solid

    low, high = side.min(axis=0) - 0.12, side.max(axis=0) + 0.12
    return mesh_field(field, (*low, -half - 0.12), (*high, half + 0.12), cell, triangles)


def line(a, b, width=7):
    """A straight groove between two pixels, as an outline."""
    ax, ay, bx, by = *a, *b
    reach = math.hypot(bx - ax, by - ay)
    dx, dy = (by - ay) / reach * width / 2, (ax - bx) / reach * width / 2
    return [(ax - dx, ay - dy), (bx - dx, by - dy), (bx + dx, by + dy), (ax + dx, ay + dy)]


def lines(*points, width=7, closed=True):
    """Grooves along a chain of pixels."""
    ends = zip(points, points[1:] + points[:1] if closed else points[1:])
    return [line(a, b, width) for a, b in ends]


def stud(x, y, side, surface, radius, rise, edge=0.02, segments=24):
    """A small round detail standing `rise` proud of a side wall."""
    middle = side * (surface + (rise - 0.1) / 2)
    return disc(*px(x, y), middle, radius, rise + 0.1, edge, normal=Vector((0, 0, side)), segments=segments)


def screw(x, y, side, part, radius=0.26):
    """A black screw hole lying flat on whatever surface `part` has there."""
    middle = part.matrix_world.translation
    start, ahead = at(*px(x, y), side * 10), at(0, 0, -side)
    hit, normal, _, _ = part_tree(part).ray_cast(start - middle, ahead)
    spot = MODEL_TO_BLENDER.inverted() @ (hit + middle)
    facing = MODEL_TO_BLENDER.inverted().to_3x3() @ normal
    return disc(*spot, radius, 0.024, 0.004, normal=facing, segments=24)


def relief(outlines, surface, rise=0.03, sides=BOTH, edge=0.0):
    """Thin plates standing `rise` proud of a side wall."""
    return [
        side_plate(px, [outline], (rise + 0.05) / 2, edge, side * (surface + (rise - 0.05) / 2))
        for side in sides for outline in outlines
    ]


def letter(text, x, y, side, surface, size, spec):
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    obj.data.offset = 0.01
    obj.data.extrude = 0.02
    obj.data.align_x, obj.data.align_y = "CENTER", "CENTER"
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    turn = Matrix.Rotation(0 if side == LEFT else math.pi, 4, "Y")
    obj.matrix_world = Matrix.Translation(at(*px(x, y), side * surface)) @ MODEL_TO_BLENDER @ turn
    return finish(obj, f"print_{text.lower()}", spec)


def tube(x, y, start, end, outer, inner, depth):
    """An open tube along the gun, from pixel `start` to `end`."""
    left, middle = px(start, y)
    right = px(end, y)[0]
    profile = [
        (0.02, left + depth), (inner, left + depth), (inner, left + 0.04), (inner + 0.04, left),
        (outer - 0.06, left), (outer, left + 0.06), (outer, right), (0.02, right),
    ]
    count = 64
    vertices = [
        at(along, middle + r * math.cos(2 * math.pi * s / count), r * math.sin(2 * math.pi * s / count))
        for r, along in profile for s in range(count)
    ]
    faces = [
        (ring * count + s, ring * count + (s + 1) % count, (ring + 1) * count + (s + 1) % count, (ring + 1) * count + s)
        for ring in range(len(profile) - 1) for s in range(count)
    ]
    mesh = bpy.data.meshes.new("tube")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new("tube", mesh)
    bpy.context.collection.objects.link(obj)
    return obj


SLIDE_FRONT = [
    (230, 79), (440, 76), (457, 92), (955, 91), (955, 280), (230, 283),
]
SLIDE_NOSE = [(64, 200), (68, 122), (94, 88), (205, 79), (238, 79), (238, 283), (66, 284)]
SLIDE_REAR = [
    (932, 91), (1144, 90), (1161, 70), (1545, 76), (1572, 92), (1595, 128), (1618, 190),
    (1632, 274), (932, 278),
]
FRAME = [
    (70, 278), (1556, 270), (1580, 300), (1650, 300), (1690, 345), (1737, 389), (1734, 421),
    (1700, 436), (1655, 446), (1625, 460), (1595, 492), (1573, 530), (1572, 620), (1560, 700),
    (1335, 745), (1300, 700), (1250, 672), (1195, 672), (1120, 690), (1000, 680), (802, 684),
    (796, 600), (775, 562), (672, 560), (672, 352), (70, 352),
]
GUARD = [
    (912, 556), (919, 520), (940, 490), (978, 468), (1235, 466), (1258, 482), (1266, 540),
    (1256, 605), (1228, 636), (1000, 643), (950, 626), (924, 600),
]
GRIP = [
    (1300, 440), (1470, 420), (1600, 470), (1577, 515), (1572, 563), (1592, 613), (1639, 672),
    (1689, 750), (1744, 872), (1776, 1003), (1784, 1116), (1779, 1146), (1760, 1166), (1734, 1176),
    (1480, 1228), (1436, 1232), (1412, 1205), (1402, 1150), (1374, 1000), (1345, 870), (1322, 740),
    (1306, 620),
]
GRIP_PANEL = [
    (1345, 496), (1560, 492), (1556, 560), (1572, 620), (1625, 690), (1672, 768), (1722, 880),
    (1752, 1005), (1757, 1124), (1512, 1130), (1440, 850),
]
POD = [
    (106, 482), (232, 350), (665, 338), (690, 400), (700, 592), (594, 694), (170, 694), (100, 604),
]
HAMMER = [
    (1590, 190), (1685, 190), (1700, 206), (1722, 250), (1738, 282), (1748, 318), (1761, 345),
    (1761, 370), (1737, 384), (1690, 380), (1600, 330),
]
TRIGGER_OUTLINE = [
    (1112, 474), (1195, 468), (1234, 500), (1250, 552), (1240, 606), (1212, 636), (1104, 630),
    (1130, 602), (1143, 556), (1136, 512),
]


def slide_section(half, chamfer):
    """The slide from the front: upright sides and sloping shoulders."""
    top, shoulder, bottom = 7.4, px(0, 84)[1] - chamfer * 0.9, px(0, 300)[1]
    crown = px(0, 68)[1]
    return [
        (-half, bottom), (half, bottom), (half, shoulder), (half - chamfer * 0.35, shoulder + chamfer * 0.55),
        (half - chamfer, crown), (half - chamfer, top), (chamfer - half, top), (chamfer - half, crown),
        (chamfer * 0.35 - half, shoulder + chamfer * 0.55), (-half, shoulder),
    ]


def grip_waist(y):
    """The grip is flush with the frame at its top and swells below."""
    return 0.16 * smoothstep(px(0, 720)[1], px(0, 500)[1], y)


def build_body():
    recess = [(684, 347), (792, 347), (792, 472), (684, 472)]
    pieces = [
        hull(SLIDE_FRONT, SLIDE_FRONT_HALF, 0.05, slide_section(SLIDE_FRONT_HALF, 0.45), triangles=2_500),
        hull(SLIDE_NOSE, SLIDE_HALF, 0.05, slide_section(SLIDE_HALF, 0.5), triangles=2_500),
        hull(SLIDE_REAR, SLIDE_HALF, 0.05, slide_section(SLIDE_HALF, 0.5), triangles=4_000),
        hull(FRAME, FRAME_HALF, 0.12, holes=[smooth_outline(GUARD)], pockets=[(recess, 0.6)], triangles=9_000),
        hull(smooth_outline(GRIP), GRIP_HALF, 0.75, narrow=grip_waist),
        hull(POD, POD_HALF, 0.05, chamfer=0.42, triangles=4_000),
        hull(HAMMER, 0.72, 0.08, triangles=1_500),
        # The tube that shows through the opening ahead of the trigger guard.
        barrel(px, 738, 412, 0.74, 1.6),
        side_plate(px, [[(88, 90), (100, 78), (160, 52), (190, 52), (204, 84)]], 0.2, 0.03),
        side_plate(px, [[(1383, 78), (1401, 45), (1468, 43), (1468, 78)]], 0.62, 0.04),
        *(side_plate(px, [[(1462, 78), (1468, 43), (1492, 17), (1521, 16), (1537, 78)]], 0.22, 0.03, z) for z in (-0.4, 0.4)),
        side_plate(px, [[(1490, 1200), (1736, 1160), (1722, 1245), (1525, 1252)]], 1.15, 0.08),
        side_plate(px, [[(58, 478), (120, 478), (120, 572), (78, 572), (62, 540)]], 0.75, 0.06),
        # Bands around the underside of the pod.
        *(side_plate(px, [[(x, 640), (x + 34, 640), (x + 34, 700), (x, 700)]], 1.62, 0.04) for x in (330, 420, 510)),
    ]
    pieces += relief([
        rounded([(1562, 308), (1646, 312), (1592, 362)], 10),
        rounded([(322, 148), (836, 148), (836, 234), (322, 234)], 16),
    ], FRAME_HALF, 0.06)
    pieces += relief([[(1290, 300), (1540, 300), (1572, 474), (1338, 474)]], FRAME_HALF, 0.05)
    pieces += [
        stud(x, y, side, half, radius, 0.06)
        for side in BOTH for x, y, radius, half in (
            (820, 362, 0.15, FRAME_HALF), (855, 470, 0.19, FRAME_HALF), (1288, 617, 0.37, FRAME_HALF),
            (865, 306, 0.34, FRAME_HALF), (324, 330, 0.24, POD_HALF - 0.36), (588, 330, 0.24, POD_HALF - 0.36),
        )
    ]
    # The slide catch is on the left side only.
    pieces += relief([rounded([(806, 296), (936, 288), (930, 318), (826, 332)], 8)], FRAME_HALF, 0.16, (LEFT,), 0.03)
    body = settle(finish(recenter(join(pieces)), "body", SHELL))
    panels = hull(smooth_outline(GRIP), GRIP_HALF, 0.75, narrow=grip_waist, grow=0.035, trim=rounded(GRIP_PANEL, 22))
    settle(finish(recenter(panels), "grip_panels", PANEL))
    return body


def build_seams(body):
    grooves = [line((1064 + n * 28, 100), (1118 + n * 28.4, 268), 9) for n in range(10)]
    pieces = relief(grooves, SLIDE_HALF, 0.006)
    pieces += relief([
        *lines((1040, 292), (1284, 292), (1300, 412), (1070, 412)),
        *lines((1292, 440), (1310, 600), (1322, 700), closed=False),
        rounded([(1085, 313), (1240, 313), (1240, 331), (1085, 331)], 9),
        line((240, 300), (672, 300), 12),
    ], FRAME_HALF, 0.006)
    pieces += relief([
        *lines((415, 356), (655, 350), (655, 402), (440, 402)),
        *lines((442, 440), (612, 440), (612, 488), (442, 488)),
        line((296, 548), (296, 660)),
    ], POD_HALF, 0.006)
    ring = arc(295, 432, 112, -58, 100, 24)
    pieces += relief([line(a, b, 6) for a, b in zip(ring, ring[1:])], POD_HALF, 0.006)
    ring = arc(295, 432, 158, 70, 134, 12)
    pieces += relief([line(a, b, 14) for a, b in zip(ring, ring[1:])], POD_HALF, 0.006)
    # Serrations on the back of the hammer.
    for n in range(7):
        x, y = 1692 + n * 7.6, 212 + n * 16.5
        pieces.append(side_plate(px, [line((x - 7, y + 3), (x + 9, y - 4), 6)], 0.73, 0.01))
    finish(join(pieces), "seams", SEAM)

    holes = [(310, 119), (885, 133), (1495, 133), (1610, 400), (860, 612), (335, 592)]
    screws = [screw(x, y, RIGHT, body) for x, y in holes]
    screws.append(screw(1622, 1073, RIGHT, bpy.data.objects["grip_panels"]))
    finish(join(screws), "screw_holes", BLACK)


def build_muzzle():
    finish(recenter(join([
        tube(0, 412, 20, 160, 0.86, 0.66, 0.35),
        tube(0, 200, 32, 90, 1.03, 0.8, 0.7),
    ])), "muzzle", SHELL)
    finish(barrel(px, 86, 200, 0.79, 0.04, 0.005), "muzzle_bore", BLACK)
    finish(barrel(px, 44, 412, 0.64, 0.06, 0.01), "muzzle_lens", BLACK)


def build_controls():
    for name, side in (("a", LEFT), ("b", RIGHT)):
        x, y = px(295, 432)
        rim = disc(x, y, side * POD_HALF, 0.8, 0.03, 0.008, normal=Vector((0, 0, side)))
        finish(rim, f"ring_{name}", SEAM)
        dome = ellipsoid((x, y, side * (POD_HALF - 0.02)), (0.71, 0.71, 0.3))
        finish(dome, f"button_{name}", RED)
        letter(name.upper(), 186, 520, side, POD_HALF + 0.005, 0.42, SEAM)
    trigger = finish(recenter(join([
        side_plate(px, [smooth_outline(TRIGGER_OUTLINE, 1)], 0.5, 0.08),
        *(stud(x, y, side, 0.5, 0.27, 0.05) for side in BOTH for x, y in ((1192, 514), (1192, 578))),
    ])), "trigger", TRIGGER)
    return trigger


def build_cable():
    pieces = [
        disc(*px(1592, 1262), 0, 0.36, 0.5, 0.05, normal=Vector((0, 1, 0))),
        disc(*px(1592, 1296), 0, 0.27, 0.9, 0.05, normal=Vector((0, 1, 0))),
    ]
    finish(join(pieces), "cable", BLACK)


def main():
    start_empty_scene()
    build_seams(build_body())
    build_muzzle()
    build_controls()
    build_cable()
    export(output_path(), root="gun")


main()
