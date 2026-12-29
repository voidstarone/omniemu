"""Builds the two Konami Justifier light guns and exports one as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_justifier.py \
        -- Sources/OmniEmu/Resources/gun_justifier.usdz sega

`sega` is the blue revolver for the Genesis and Super Nintendo; `psx`, for
gun_justifier_psx.usdz, is the green gun for the PlayStation, sold elsewhere
as the Hyper Blaster. They share a name but not a shape. Outlines are in the
pixels of a photo of each gun's left side (1536 and 1600 pixels wide). The
guns point along -x with the left side toward the viewer (+z). The clickable
parts are `trigger` and `button_start` (left), and on the PlayStation gun
`button_back` (at the rear). The moulded logos are left off.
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
    MODEL_TO_BLENDER, at, disc, export, finish, join, output_path, slab, start_empty_scene,
)
from partskit import part_tree, surface_z  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smoothstep  # noqa: E402
from tracekit import Trace, arc, box, recenter, region, rounded, settle  # noqa: E402

VARIANT = sys.argv[sys.argv.index("--") + 2]
BLUE = VARIANT == "sega"

SHELL = ("shell", (0.07, 0.42, 0.68) if BLUE else (0.22, 0.78, 0.065), 0.32)
PANEL = ("panel", (0.06, 0.38, 0.62) if BLUE else (0.2, 0.72, 0.06), 0.6)
SEAM = ("seam", (0.02, 0.17, 0.3) if BLUE else (0.06, 0.28, 0.015), 0.6)
GREY = ("control", (0.33, 0.31, 0.32), 0.45)
BLACK = ("black", (0.012, 0.012, 0.014), 0.35)

px = Trace((768, 435), 60) if BLUE else Trace((795, 575), 56)
BOTH = (LEFT, RIGHT)


def hull(outline, half, edge, section=None, holes=(), pockets=(), chamfer=0.0, narrow=None, grow=0.0,
         trim=None, carve=None, triangles=5_000, cell=0.045):
    """A moulded part: the traced side view, `half` a width either side of the
    middle and rounded by `edge`. `section` is an outline in (z, y) centimetres
    that trims it as seen from the front, and `pockets` are (outline, half)
    areas sunk to a smaller width. `narrow` tells how much thinner the part is
    at a height. `grow` swells it and `trim` keeps one area of the side
    view. `carve` is a field to cut away."""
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
        if carve:
            solid = intersect(solid, -carve(x, y, z), 0.05)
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


def trapezoid(narrow, wide, top, bottom):
    """A section with sloping sides between two photo heights."""
    high, low = px(0, top)[1], px(0, bottom)[1]
    return [(-wide, low - 9), (wide, low - 9), (wide, low), (narrow, high), (-narrow, high), (-wide, low)]


def ring_line(x, y, side, surface, radius, width):
    """A round groove in a side wall; pixels."""
    points = arc(x, y, radius, 0, 360, 48)
    outline = [points[:-1], arc(x, y, radius - width, 0, 360, 48)[:-1]]
    return side_plate(px, outline, 0.03, 0, side * (surface - 0.02))


def inside(x, y, outline):
    return float(region(outline, np.array([[x]]), np.array([[y]])).squeeze()) < 0


def checkering(outline, part, step=0.27, height=0.05):
    """Little pyramids over a panel, following the surface of `part`."""
    outline = np.asarray(px.outline(outline))
    (left, low), (right, high) = outline.min(axis=0), outline.max(axis=0)
    vertices, faces = [], []
    for row in range(int((high - low) / step * 2) + 1):
        for column in range(int((right - left) / step) + 1):
            x = left + (column + 0.5 * (row % 2)) * step
            y = low + row * step / 2
            w = step * 0.47
            corners = [(x - w, y), (x, y - w), (x + w, y), (x, y + w)]
            if not all(inside(*corner, outline) for corner in corners):
                continue
            depth = [surface_z([part], *corner) - 0.01 for corner in corners]
            tip = surface_z([part], x, y) + height
            for side in BOTH:
                base = len(vertices)
                vertices += [at(cx, cy, side * z) for (cx, cy), z in zip(corners, depth)] + [at(x, y, side * tip)]
                for n in range(4):
                    face = (base + n, base + (n + 1) % 4, base + 4)
                    faces.append(face if side == LEFT else face[::-1])
    mesh = bpy.data.meshes.new("checkering")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("checkering", mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def cable(x, y, lean, length=5):
    x, y = px(x, y)
    lean = Vector((*lean, 0)).normalized()
    middle = (x + lean.x * length * 0.15, y + lean.y * length * 0.15)
    finish(disc(*middle, 0, 0.26, length * 0.3, 0.04, normal=lean, segments=32), "cable", BLACK)


# The blue revolver.

REVOLVER_FRAME = [
    (690, 36), (921, 34), (954, 23), (1024, 25), (1094, 60), (1094, 77), (1106, 95), (1131, 97),
    (1142, 119), (1188, 166), (1216, 183), (1248, 216), (1283, 228), (1286, 283), (1300, 347), (1290, 470),
    (1182, 509), (1137, 505), (1109, 517),
    *((940 + 163 * x, 478 + 139 * y) for x, y in arc(0, 0, 1, 35, 172, 28)),
    (768, 433), (742, 412), (686, 401),
    (682, 310), (690, 240),
]
REVOLVER_GUARD = [
    (857, 408), (941, 402), (982, 399), (1023, 410), (1046, 434), (1054, 466), (1040, 524), (1004, 561),
    (974, 573), (934, 571), (888, 552), (857, 524), (834, 474), (834, 430),
]
REVOLVER_GRIP = [
    (1282, 224), (1289, 283), (1313, 347), (1350, 388), (1400, 440), (1436, 481), (1486, 577), (1507, 657),
    (1519, 760), (1521, 850), (1470, 856), (1288, 852), (1262, 838), (1266, 678), (1256, 620), (1237, 570),
    (1212, 533), (1182, 509), (1140, 495), (1148, 410), (1172, 340), (1215, 272),
]
REVOLVER_PANEL = [
    (1345, 405), (1385, 432), (1435, 498), (1477, 590), (1499, 680), (1506, 768), (1326, 768), (1326, 690),
    (1318, 612), (1292, 545), (1256, 482),
]
REVOLVER_TRIGGER = [
    (958, 392), (1004, 392), (1012, 440), (1015, 470), (1008, 505), (988, 540), (967, 536), (983, 500),
    (986, 465), (978, 430),
]
REVOLVER_HALF = 1.08


def drum():
    """The cylinder with its six flutes and the notches behind them."""
    front, back = px(758, 0)[0], px(1028, 0)[0]
    flute_end = px(915, 0)[0]
    middle = px(0, 195)[1]
    radius = 1.83

    def field(x, y, z):
        up = y - middle
        solid = intersect(np.hypot(up, z) - radius, np.maximum(front - x, x - back), 0.07)
        for n in range(6):
            angle = math.radians(60 * n)
            out, across = up * math.sin(angle) + z * math.cos(angle), up * math.cos(angle) - z * math.sin(angle)
            run = np.maximum(x - flute_end, 0) * 0.6
            solid = intersect(solid, 0.52 - np.sqrt((out - radius - 0.32) ** 2 + across**2 + run**2), 0.03)
            angle += math.radians(30)
            out, across = up * math.sin(angle) + z * math.cos(angle), up * math.cos(angle) - z * math.sin(angle)
            notch = np.maximum(np.maximum(np.abs(x - back + 0.62) - 0.34, np.abs(across) - 0.17), radius - 0.12 - out)
            solid = np.maximum(solid, -notch)
        return solid

    r = radius + 0.1
    return mesh_field(field, (front - 0.1, middle - r, -r), (back + 0.1, middle + r, r), 0.045, 11_000)


def build_revolver():
    guard_area = [(700, 418), (790, 418), (850, 396), (1040, 398), (1085, 470), (1085, 520), (1130, 640), (700, 640)]
    window = [(750, 82), (1033, 88), (1033, 309), (750, 309)]
    collar = arc(0, px(0, 130)[1], 1.55, 0, 180, 20)
    collar = [(-1.55, px(0, 196)[1]), (-1.25, px(0, 212)[1]), (-1.25, -9), (1.25, -9), (1.25, px(0, 212)[1]), (1.55, px(0, 196)[1])] + collar
    grip = smooth_outline(REVOLVER_GRIP)
    pieces = [
        hull(REVOLVER_FRAME, REVOLVER_HALF, 0.12, holes=[smooth_outline(REVOLVER_GUARD)], pockets=[(guard_area, 0.72), (window, 0.3)], triangles=9_000),
        hull([(648, 34), (762, 34), (762, 312), (684, 312), (672, 288), (648, 262)], 1.6, 0.05, collar, triangles=5_000),
        hull(grip, 1.5, 1.05, triangles=8_000),
        drum(),
        # The recoil shield behind the drum.
        disc(*px(1044, 195), 0, 1.6, 0.42, 0.2, normal=Vector((1, 0, 0)), segments=64),
        barrel(px, 366, 127, 1.27, px.length(584)),
        barrel(px, 366, 229, 0.55, px.length(584)),
        side_plate(px, [[(74, 160), (658, 160), (658, 240), (74, 240)]], 0.36, 0.02),
        side_plate(px, [[(90, 80), (90, 53), (586, 44), (660, 36), (660, 80)]], 0.5, 0.05),
        side_plate(px, [[(30, 80), (39, 32), (49, 20), (66, 17), (90, 25), (176, 52), (176, 80)]], 0.3, 0.06),
        side_plate(px, [[(1022, 66), (1022, 27), (1040, 13), (1074, 12), (1090, 22), (1098, 62)]], 1.0, 0.05),
        side_plate(px, [rounded([
            (1130, 118), (1146, 120), (1200, 100), (1234, 84), (1244, 104), (1204, 131), (1188, 152), (1206, 185), (1150, 185),
        ], 7)], 0.36, 0.05),
        # Bosses for the screws along the barrel.
        *(barrel_boss(x, y, half) for x, y, half in ((617, 50, 0.72), (55, 228, 0.6), (482, 223, 0.6))),
    ]
    body = settle(finish(recenter(join(pieces)), "body", SHELL))

    panel = hull(grip, 1.5, 1.05, grow=0.03, trim=REVOLVER_PANEL, triangles=5_000)
    settle(finish(recenter(panel), "grip_panels", PANEL))
    points = np.asarray(REVOLVER_PANEL, float)
    inset = [tuple(p) for p in points.mean(axis=0) + (points - points.mean(axis=0)) * 0.96]
    finish(checkering(inset, panel), "checkering", SHELL)

    seams = [ring_line(1128, 230, LEFT, REVOLVER_HALF, 40, 4)]
    seams += relief([[(1118, 286), (1138, 286), (1128, 275)]], REVOLVER_HALF, 0.012, (LEFT,))
    seams += relief(lines((882, 320), (1026, 320), (1026, 358), (882, 358), width=3), REVOLVER_HALF, 0.006)
    finish(join(seams), "seams", SEAM)
    letter("START", 1128, 299, LEFT, REVOLVER_HALF + 0.005, 0.3, SEAM)

    screws = [(55, 38), (617, 50), (55, 228), (482, 223), (1062, 42), (784, 381), (1114, 445), (1275, 381), (1457, 801)]
    finish(join([screw(x, y, LEFT, body) for x, y in screws]), "screw_holes", BLACK)

    finish(recenter(join([tube(0, 229, 34, 80, 0.55, 0.36, 0.3), tube(0, 127, 16, 80, 1.27, 0.95, 0.8)])), "muzzle", SHELL)
    finish(barrel(px, 63, 127, 0.94, 0.04, 0.005), "muzzle_bore", BLACK)
    start = stud(1128, 230, LEFT, REVOLVER_HALF, 0.58, 0.16, 0.06, 48)
    finish(recenter(start), "button_start", SHELL)
    finish(recenter(side_plate(px, [smooth_outline(REVOLVER_TRIGGER, 1)], 0.3, 0.07)), "trigger", BLACK)
    # The socket for the second gun, under the grip.
    finish(slab(*px(1360, 853), 0, (1.15, 0.05, 1.0), 0.01), "socket", BLACK)
    cable(1455, 855, (0.1, -1))


def barrel_boss(x, y, half):
    return disc(*px(x, y), 0, 0.34, half * 2, 0.04, normal=Vector((0, 0, 1)), segments=32)


# The green PlayStation gun.

BLASTER_FRAME = [
    (960, 230), *arc(1135, 268, 149, 212, 268, 14), (1176, 119), (1262, 119), (1306, 207),
    (1298, 244), (1354, 353), (1354, 362), (1331, 385), (1317, 413), (1315, 445), (1290, 520), (1141, 552),
    (1120, 534), (1083, 532), (1042, 564), (996, 580), (935, 576), (930, 586), (907, 586), (889, 584), (858, 568), (835, 545),
    (815, 500), (805, 350),
]
BLASTER_GUARD = [
    (849, 465), (856, 440), (880, 415), (925, 385), (1010, 383), (1050, 415), (1076, 465), (1070, 505),
    (1040, 535), (1004, 546), (928, 550), (904, 542), (870, 522), (851, 491),
]
FORE_END = [
    (180, 246), (810, 238), (812, 536), (752, 538), (737, 515), (734, 490), (323, 494), (291, 488), (241, 462),
    (185, 410), (178, 370),
]
BLASTER_GRIP = [
    (1300, 380), (1316, 430), (1320, 467), (1339, 499), (1410, 577), (1443, 628), (1471, 684), (1491, 736),
    (1507, 796), (1522, 880), (1518, 913), (1486, 950), (1411, 1001), (1331, 1044), (1309, 1041), (1281, 1023),
    (1265, 998), (1227, 970), (1222, 945), (1260, 892), (1258, 872), (1200, 700), (1152, 569), (1130, 500), (1120, 420),
]
BLASTER_PANELS = [
    [(1207, 565), (1232, 526), (1300, 524), (1338, 560), (1400, 625), (1442, 680), (1466, 725), (1312, 878), (1288, 855), (1225, 640)],
    [(1476, 746), (1513, 880), (1506, 914), (1410, 986), (1330, 1022), (1288, 1000), (1286, 966), (1342, 890)],
]
BLASTER_TRIGGER = [
    (958, 385), (1000, 385), (1012, 440), (1014, 470), (1003, 505), (987, 530), (971, 526), (985, 490), (986, 450), (974, 415),
]
FORE_HALF = 1.72
VENT_HALF = 1.5
DIAL_HALF = 1.72


def finger_grooves(x, y, z):
    """Four scallops down each side of the fore-end and under it."""
    solid = np.inf
    for pixel in (335, 440, 545, 655):
        cx, top = px(pixel, 372)
        bottom = px(0, 497)[1]
        side = np.sqrt((x - cx) ** 2 + np.maximum(y - top, 0) ** 2 + (np.abs(z) - FORE_HALF - 0.32) ** 2) - 0.66
        under = np.hypot(x - cx, y - bottom + 0.62) - 0.82
        solid = np.minimum(np.minimum(solid, side), under)
    return solid


def start_dish(x, y, z):
    """The hollow around START, on the left side only."""
    cx, cy = px(1195, 268)
    return np.sqrt((x - cx) ** 2 + (y - cy) ** 2 + (z - DIAL_HALF - 1.9) ** 2) - 2.12


def grip_waist(y):
    """The grip grows out of the frame and swells below."""
    return 0.17 * smoothstep(px(0, 640)[1], px(0, 440)[1], y)


def build_blaster():
    grip = smooth_outline(BLASTER_GRIP)
    slots = [(box(903, y, 63, 10, 9.9), VENT_HALF - 0.14) for y in (252, 286, 322)]
    rear_plate = [(1156, 128), (1262, 128), (1304, 210), (1290, 268), (1272, 264), (1246, 192), (1216, 160), (1170, 142)]
    pieces = [
        hull(BLASTER_FRAME, 1.32, 0.12, holes=[smooth_outline(BLASTER_GUARD)], triangles=8_000),
        hull(FORE_END, FORE_HALF, 0.1, carve=finger_grooves, triangles=14_000),
        hull([(416, 193), (1010, 181), (1010, 262), (416, 262)], 1.4, 0.05, trapezoid(0.75, 1.4, 183, 236), triangles=2_000),
        hull([(808, 231), (980, 228), (1000, 348), (808, 350)], VENT_HALF, 0.05, pockets=slots, triangles=6_000),
        hull(arc(1135, 268, 148, 0, 354, 60), DIAL_HALF - 0.1, 0.12, triangles=4_000),
        hull(arc(1135, 268, 116, 0, 354, 60), DIAL_HALF, 0.05, carve=start_dish, triangles=6_000),
        hull(grip, 1.5, 0.85, narrow=grip_waist, triangles=6_000),
        barrel(px, 275, 286, 1.45, px.length(290), 0.12),
        side_plate(px, [smooth_outline([(144, 215), (161, 158), (183, 138), (210, 146), (304, 199), (304, 215)], 1)], 0.36, 0.06),
        side_plate(px, [[(1174, 124), (1187, 107), (1237, 105), (1270, 124)]], 0.55, 0.04),
    ]
    pieces += relief([rear_plate], 1.32, 0.12, edge=0.03)
    body = settle(finish(recenter(join(pieces)), "body", SHELL))
    panels = [hull(grip, 1.5, 0.85, narrow=grip_waist, grow=0.04, trim=rounded(p, 26), triangles=3_500) for p in BLASTER_PANELS]
    panels = settle(finish(recenter(join(panels)), "grip_panels", PANEL))

    seams = [ring_line(1135, 268, side, DIAL_HALF - 0.1, 121, 5) for side in BOTH]
    finish(join(seams), "seams", SEAM)
    letter("START", 1066, 268, LEFT, DIAL_HALF + 0.005, 0.38, SEAM)
    holes = [(185, 160), (598, 303), (228, 345), (840, 396), (1286, 437), (1100, 489), (1240, 155), (860, 206)]
    screws = [screw(x, y, LEFT, body) for x, y in holes]
    screws.append(screw(1420, 936, LEFT, panels))
    finish(join(screws), "screw_holes", BLACK)

    finish(recenter(tube(0, 289, 68, 150, 1.16, 0.9, 0.7)), "muzzle", SHELL)
    finish(barrel(px, 104, 289, 0.89, 0.04, 0.005), "muzzle_bore", BLACK)
    finish(recenter(side_plate(px, [smooth_outline(BLASTER_TRIGGER, 1)], 0.34, 0.07)), "trigger", BLACK)
    finish(recenter(stud(1195, 268, LEFT, DIAL_HALF - 0.2, 0.6, 0.24, 0.05, 48)), "button_start", GREY)
    build_back_button()
    cable(1256, 955, (0, -1))


def build_back_button():
    """The special button, on the slope at the rear."""
    x, y = px(1327, 298)
    out = Vector((353 - 244, 1354 - 1298, 0)).normalized()
    rim = disc(x + out.x * 0.01, y + out.y * 0.01, 0, 0.66, 0.06, 0.01, normal=out)
    finish(rim, "ring_button_back", SEAM)
    finish(disc(x, y, 0, 0.56, 0.44, 0.08, normal=out), "button_back", GREY)


def main():
    start_empty_scene()
    build_revolver() if BLUE else build_blaster()
    export(output_path(), root="gun")


main()
