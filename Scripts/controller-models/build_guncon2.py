"""Builds the Namco GunCon 2 (G-Con 2, NPC-106) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_guncon2.py \
        -- Sources/OmniEmu/Resources/gun_guncon2.usdz

The Japanese black gun with light grey controls. Outlines are in the pixels
of a photo of its right side, mirrored and scaled to 1900 pixels wide. The
muzzle, START and SELECT come from a photo of the left side, the d-pad and
the widths from one of the back. The gun points along -x with its left side
toward the viewer (+z). The clickable parts are `trigger`, `button_a` (left),
`button_b` (right), `button_select` and `button_start` (left), `button_c`
(under the grip) and `dpad_up` and so on (at the back). The moulded logos are
left off.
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
    MODEL_TO_BLENDER, at, disc, export, finish, join, output_path, start_empty_scene,
)
from partskit import build_cross, part_tree  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance  # noqa: E402
from tracekit import Trace, arc, box, plate, recenter, region, rounded, settle  # noqa: E402

SHELL = ("shell", (0.035, 0.035, 0.042), 0.38)
PANEL = ("panel", (0.045, 0.045, 0.052), 0.65)
SEAM = ("seam", (0.008, 0.008, 0.01), 0.7)
CONTROL = ("control", (0.62, 0.61, 0.58), 0.4)
CONTROL_DARK = ("control_dark", (0.085, 0.085, 0.095), 0.45)
BLACK = ("black", (0.006, 0.006, 0.008), 0.4)
LENS = ("lens", (0.12, 0.02, 0.03), 0.15)

px = Trace((1010, 500), 65)
BOTH = (LEFT, RIGHT)

SLIDE_HALF = 1.5
FRAME_HALF = 1.36
PANEL_HALF = 1.54
POD_HALF = 1.72
REAR_HALF = 1.85
GRIP_HALF = 1.6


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


HOOD = [(368, 214), (364, 170), (368, 118), (386, 92), (459, 84), (632, 81), (652, 90), (668, 108), (668, 214)]
TOP_REAR = [(950, 214), (950, 78), (1106, 84), (1284, 102), (1326, 118), (1340, 142), (1340, 214)]
REAR_BLOCK = [(1195, 142), (1336, 130), (1388, 214), (1449, 323), (1322, 323), (1318, 262), (1195, 258)]
FRAME = [
    (445, 205), (1210, 205), (1325, 260), (1420, 300), (1420, 420), (1345, 480), (1290, 530), (1258, 548),
    (1234, 546), (1173, 537), (1119, 555), (921, 551), (895, 543), (890, 522), (907, 469), (904, 426),
    (904, 388), (877, 388), (853, 437), (797, 434), (768, 398), (755, 350), (445, 350),
]
GUARD = [
    (962, 384), (978, 362), (1005, 349), (1180, 347), (1222, 360), (1246, 386), (1253, 420), (1242, 462),
    (1225, 482), (1184, 496), (1110, 486), (984, 462), (964, 444), (954, 415),
]
SIDE_PANEL = [
    (447, 216), (935, 216), (992, 173), (1130, 173), (1192, 234), (1318, 262), (1318, 290), (950, 290),
    (890, 328), (752, 328), (700, 285), (655, 285), (655, 252), (560, 250), (500, 298), (447, 298),
]
POD = [
    (384, 305), (700, 308), (762, 350), (786, 490), (774, 514), (600, 506), (430, 478), (384, 436), (376, 372),
]
GRIP = [
    (1322, 318), (1449, 318), (1453, 350), (1504, 386), (1512, 440), (1530, 490), (1583, 559), (1623, 637),
    (1655, 720), (1675, 790), (1690, 870), (1690, 915), (1655, 953), (1480, 946), (1440, 926), (1345, 921),
    (1337, 905), (1338, 790), (1305, 690), (1258, 552), (1290, 500), (1318, 430),
]
GRIP_PANEL = [
    (1332, 336), (1414, 336), (1424, 388), (1452, 428), (1508, 468), (1578, 580), (1628, 700), (1666, 830),
    (1666, 890), (1462, 890), (1402, 700), (1350, 490),
]
C_BUTTON = [(1364, 890), (1572, 905), (1572, 950), (1556, 973), (1386, 966), (1364, 948)]
TRIGGER_OUTLINE = [
    (1148, 345), (1205, 345), (1207, 376), (1190, 415), (1160, 460), (1132, 486), (1116, 482), (1140, 440), (1152, 400),
]


def arched(half, shoulder, top):
    """The slide from the front: upright sides under a round top."""
    middle, crown, bottom = px(0, shoulder)[1], px(0, top)[1], px(0, 240)[1]
    curve = arc(0, 0, 1, 0, 180, 20)
    return [(-half, bottom), (half, bottom)] + [(half * x, middle + (crown - middle) * y) for x, y in curve]


def tapered(narrow, wide):
    """The block behind the slide, wider at its foot."""
    top, bottom = px(0, 110)[1], px(0, 335)[1]
    return [(-wide, bottom), (wide, bottom), (narrow, top), (-narrow, top)]


def build_body():
    pieces = [
        hull(HOOD, SLIDE_HALF, 0.06, arched(SLIDE_HALF, 150, 80), triangles=2_800),
        # The round barrel that shows between the hood and the rear of the slide.
        hull([(640, 109), (960, 111), (960, 214), (640, 214)], SLIDE_HALF - 0.08, 0.04, arched(SLIDE_HALF - 0.08, 175, 108), triangles=2_500),
        hull(TOP_REAR, SLIDE_HALF, 0.06, arched(SLIDE_HALF, 142, 78), triangles=2_800),
        hull(REAR_BLOCK, REAR_HALF, 0.14, tapered(1.5, REAR_HALF), triangles=3_000),
        hull(FRAME, FRAME_HALF, 0.1, holes=[smooth_outline(GUARD)], triangles=6_000),
        hull(POD, POD_HALF, 0.16, triangles=3_500),
        hull(rounded(GRIP, 16), GRIP_HALF, 0.85, triangles=4_500),
        # Two rods lie on the barrel ahead of the rear slide.
        *(barrel(px, 918, y, 0.17, 1.15, 0.03, z) for y, z in ((101, 0.34), (101, -0.34), (133, 1.32), (133, -1.32))),
        side_plate(px, [[(440, 88), (470, 72), (520, 74), (532, 88)]], 0.16, 0.03),
        side_plate(px, [[(1118, 96), (1118, 78), (1245, 79), (1258, 70), (1282, 110)]], 0.62, 0.03),
        *(side_plate(px, [[(1236, 104), (1246, 78), (1271, 55), (1291, 54), (1286, 106)]], 0.36, 0.03, z) for z in (-0.44, 0.44)),
        barrel(px, 410, 267, 0.56, 1.3, 0.05),
    ]
    pieces += relief([SIDE_PANEL], FRAME_HALF, PANEL_HALF - FRAME_HALF, edge=0.04)
    pieces += relief([[(500, 297), (560, 251), (653, 251), (653, 297)]], FRAME_HALF, 0.26, edge=0.03)
    pieces += [
        stud(x, y, side, half, radius, 0.05)
        for side in BOTH for x, y, half, radius in (
            (565, 268, FRAME_HALF + 0.26, 0.1), (630, 268, FRAME_HALF + 0.26, 0.1),
            (485, 327, POD_HALF, 0.16), (657, 330, POD_HALF, 0.16), (1268, 420, FRAME_HALF, 0.1),
        )
    ]
    pieces += [stud(1306, 484, side, GRIP_HALF - 0.12, 0.62, 0.09, 0.03, 40) for side in BOTH]
    body = settle(finish(recenter(join(pieces)), "body", SHELL))
    panels = hull(rounded(GRIP, 16), GRIP_HALF, 0.85, grow=0.04, trim=rounded(GRIP_PANEL, 22), triangles=4_000)
    return body, settle(finish(recenter(panels), "grip_panels", PANEL))


def build_seams(body, panels):
    pieces = relief([
        *lines((384, 437), (430, 446), (600, 468), (782, 474), closed=False, width=5),
    ], POD_HALF, 0.006)
    # A round cap is moulded into each side of the block behind the slide.
    ring = arc(1275, 200, 34, 0, 360, 28)
    pieces += relief([line(a, b, 4) for a, b in zip(ring, ring[1:])], 1.655, 0.01)
    # The blank pill that mirrors SELECT and START on the right side.
    ring = box(823, 272, 62, 20, 19.9)
    pieces += relief([line(a, b, 5) for a, b in zip(ring, ring[1:] + ring[:1]) if a != b], PANEL_HALF, 0.006, (RIGHT,))
    pieces += relief([line((1282, 470), (1312, 500), 6), line((1296, 462), (1326, 492), 6)], GRIP_HALF - 0.03, 0.01)
    finish(join(pieces), "seams", SEAM)

    screws = [screw(x, y, RIGHT, body, 0.2) for x, y in ((480, 387), (1240, 127), (940, 488))]
    screws += [screw(x, y, RIGHT, panels, 0.2) for x, y in ((1440, 778), (1642, 801))]
    finish(join(screws), "screw_holes", BLACK)


def build_muzzle():
    finish(recenter(tube(0, 168, 352, 400, 0.88, 0.7, 0.6)), "muzzle", SHELL)
    finish(barrel(px, 390, 168, 0.68, 0.04, 0.005), "muzzle_lens", LENS)
    finish(barrel(px, 376, 267, 0.38, 0.12, 0.01), "tube_bore", BLACK)
    finish(recenter(tube(0, 390, 358, 400, 0.4, 0.26, 0.3)), "pod_nozzle", SHELL)


def side_control(name, outline, side, surface, rise, edge, gap=5):
    """A light button in a dark recess; `gap` in pixels shows around it."""
    middle = np.mean([np.min(outline, axis=0), np.max(outline, axis=0)], axis=0)
    size = (np.max(outline, axis=0) - np.min(outline, axis=0)) / 2
    recess = [tuple(middle + (np.asarray(p) - middle) * (size + gap) / size) for p in outline]
    finish(join(relief([recess], surface, 0.008, (side,))), f"recess_{name}", SEAM)
    finish(recenter(relief([outline], surface, rise, (side,), edge)[0]), name, CONTROL)


def build_dpad():
    """The d-pad on the sloping back, built flat and then turned to face
    backward. Its right is the gun's right side."""
    up = Vector((1336 - 1449, 323 - 130, 0)).normalized()
    out = Vector((up.y, -up.x, 0))
    middle = Vector((*px(1393, 224), 0))
    place = Matrix.Translation(middle) @ Matrix(((0, 0, -1), up, out)).transposed().to_4x4()
    turn = MODEL_TO_BLENDER @ place @ MODEL_TO_BLENDER.inverted()

    before = set(bpy.data.objects)
    build_cross(0, 0, 0, 0.92, 0.3, CONTROL, rise=0.34)
    w, r = 0.36, 0.99
    socket = plate([rounded([
        (-w, -r), (w, -r), (w, -w), (r, -w), (r, w), (w, w), (w, r), (-w, r), (-w, w), (-r, w), (-r, -w), (-w, -w),
    ], 0.07)], 0.02, 0.1)
    finish(socket, "recess_dpad", SEAM)
    for obj in set(bpy.data.objects) - before:
        spec = SEAM if obj == socket else CONTROL
        bpy.context.view_layer.update()
        obj.matrix_world = turn @ obj.matrix_world
        finish(obj, obj.name, spec)


def build_controls():
    oval = box(1055, 232, 65, 37, 34)
    side_control("button_a", oval, LEFT, PANEL_HALF, 0.2, 0.09)
    side_control("button_b", oval, RIGHT, PANEL_HALF, 0.2, 0.09)
    side_control("button_select", arc(785, 270, 26, 0, 354, 40), LEFT, PANEL_HALF, 0.2, 0.09)
    side_control("button_start", arc(865, 270, 26, 0, 354, 40), LEFT, PANEL_HALF, 0.2, 0.09)
    letter("A", 1150, 268, LEFT, PANEL_HALF + 0.005, 0.32, CONTROL)
    letter("B", 1150, 268, RIGHT, PANEL_HALF + 0.005, 0.32, CONTROL)
    build_dpad()
    # C is the whole block under the grip.
    finish(recenter(side_plate(px, [C_BUTTON], 0.98, 0.09)), "button_c", CONTROL_DARK)
    trigger = side_plate(px, [smooth_outline(TRIGGER_OUTLINE, 1)], 0.42, 0.08)
    finish(recenter(trigger), "trigger", CONTROL)


def build_cable():
    x, y = px(1636, 962)
    lean = Vector((0.35, -1, 0)).normalized()
    pieces = [
        disc(x + lean.x * step * 0.32, y + lean.y * step * 0.32, 0, 0.42 - step * 0.035, 0.24, 0.05, normal=lean, segments=32)
        for step in range(5)
    ]
    finish(join(pieces), "cable", BLACK)


def main():
    start_empty_scene()
    build_seams(*build_body())
    build_muzzle()
    build_controls()
    build_cable()
    export(output_path(), root="gun")


main()
