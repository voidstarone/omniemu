"""Builds Sega's Dreamcast Gun (HKT-7800) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_dreamcast_gun.py \
        -- Sources/OmniEmu/Resources/gun_dreamcast.usdz

Outlines are traced from a photo of the gun's left side turned until the
barrel is level, in that photo's pixels; `PX` turns them into centimetres.
The buttons above the grip follow a photo of that part taken from its front.
The gun points along -x with its left side toward the viewer (+z). The logo
is left off its black badge.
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
    MODEL_TO_BLENDER, apply_modifiers, at, bevel, disc, export, finish, join, output_path, start_empty_scene,
)
from partskit import build_cross, button  # noqa: E402
from sdfkit import intersect, mesh_field  # noqa: E402
from segakit import build_cable  # noqa: E402
from sonykit import print_text  # noqa: E402
from tracekit import Trace, box, plate, recenter, region, rounded, settle  # noqa: E402

SHELL = ("shell", (0.66, 0.66, 0.61), 0.5)
SHADE = ("shade", (0.4, 0.4, 0.37), 0.6)
TRIGGER = ("trigger_orange", (0.86, 0.31, 0.015), 0.35)
PURPLE = ("purple", (0.13, 0.085, 0.42), 0.35)
CROSS = ("cross", (0.05, 0.043, 0.042), 0.45)
BLACK = ("black", (0.012, 0.012, 0.014), 0.4)
CABLE = ("cable_grey", (0.13, 0.13, 0.14), 0.6)
WINDOW = ("window", (0.03, 0.03, 0.035), 0.2)

# The gun is about 24.5 cm long.
PX = Trace((650, 760), 42)

BODY_HALF = 1.55
CORE_HALF = 1.25
GRIP_HALF = 1.5
POD_HALF = 2.1

# The button face above the grip: its front edge, and which way is up on it.
POD_TOP = PX(888, 595)
POD_TILT = math.radians(47)
POD_RIGHT = Vector((0, 0, -1))
POD_UP = Vector((-math.cos(POD_TILT), math.sin(POD_TILT), 0))
POD_OUT = Vector((math.sin(POD_TILT), math.cos(POD_TILT), 0))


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


def side_sheet(outline, side, surface, thickness, edge, sink=0.3):
    """A traced sheet standing `thickness` proud of a side wall."""
    outward = surface + thickness if side > 0 else -surface + sink
    return recenter(plate([PX.outline(outline)], outward, thickness + sink, edge))


def on_pod(obj):
    """Moves a part made facing the viewer onto the button face: x is across
    from the middle, y up from the front edge, z the height above it."""
    turn = Matrix((POD_RIGHT, POD_UP, POD_OUT)).transposed().to_4x4()
    move = Matrix.Translation(Vector((*POD_TOP, 0))) @ turn
    bpy.context.view_layer.update()
    obj.matrix_world = MODEL_TO_BLENDER @ move @ MODEL_TO_BLENDER.inverted() @ obj.matrix_world
    return obj


def build_body():
    upper = loft([
        [(236, 380, 0.7), (226, 420, 1.3), (221, 590, 1.3), (223, 606, 1.0)],
        [(257, 396, 0.85), (257, 414, BODY_HALF), (257, 592, BODY_HALF), (257, 604, 1.2)],
        [(880, 402, 0.85), (880, 422, BODY_HALF), (672, 598, BODY_HALF), (672, 606, 1.2)],
    ], 0.05)
    front_sight = side_plate(PX, [rounded([
        (238, 400), (239, 349), (286, 350), (300, 357), (310, 372), (352, 372), (376, 398), (376, 410), (238, 410),
    ], 4)], 0.75, 0.07)
    hump = side_plate(PX, [rounded([
        (640, 412), (655, 384), (660, 371), (698, 336), (790, 337), (798, 346), (801, 385), (826, 388), (852, 401),
        (930, 420), (930, 440), (640, 440),
    ], 5)], 0.85, 0.08)
    waist = side_plate(PX, [rounded([
        (640, 420), (892, 418), (892, 466), (926, 508), (906, 532), (884, 552), (870, 585), (880, 604), (800, 612),
        (640, 604),
    ], 5)], 1.42, 0.06)
    badge_panel = [side_sheet(rounded([
        (672, 520), (712, 470), (724, 463), (888, 467), (924, 508), (904, 529), (702, 528), (682, 543), (668, 592),
        (650, 592), (650, 522),
    ], 6), side, BODY_HALF - 0.02, 0.09, 0.04) for side in (LEFT, RIGHT)]
    # The line along the lower half of the barrel.
    ledges = [side_sheet([(259, 512), (672, 522), (652, 595), (259, 590)], side, BODY_HALF, 0.06, 0.03)
              for side in (LEFT, RIGHT)]
    pieces = [front_sight, hump, waist, *badge_panel, *ledges, *build_underside(), upper]
    settle(finish(recenter(join(pieces)), "body", SHELL))


def build_underside():
    guard = smooth_outline([
        (566, 737), (640, 739), (745, 739), (768, 768), (779, 800), (773, 830), (752, 852), (712, 862), (690, 861),
        (566, 822), (543, 802), (534, 778), (542, 758),
    ], 1)
    core = side_plate(PX, [rounded([
        (222, 588), (223, 624), (231, 632), (234, 682), (243, 687), (306, 688), (470, 814), (490, 842), (506, 850),
        (674, 898), (692, 901), (712, 898), (800, 872), (830, 860), (830, 588),
    ], (0, 4, 4, 6, 6, 10, 4, 8, 8, 10, 10, 10, 6, 0, 0)), guard], CORE_HALF, 0.07)
    pieces = [core]
    for side in (LEFT, RIGHT):
        pieces.append(side_sheet(
            rounded([(234, 594), (320, 594), (470, 720), (484, 800), (306, 686), (236, 685)], 5),
            side, CORE_HALF, 0.1, 0.05,
        ))
        pieces.append(side_sheet(
            rounded([(320, 667), (396, 650), (482, 722), (489, 740), (485, 800)], 6), side, CORE_HALF + 0.08, 0.09, 0.04,
        ))
        pieces.append(side_sheet(rounded([
            (560, 708), (650, 614), (664, 607), (812, 607), (808, 650), (796, 676), (764, 708),
        ], 6), side, CORE_HALF, 0.17, 0.07))
        for n in range(9):
            # The far ends disappear under the barrel.
            x0, y0 = 496 + 8.4 * n, 645 - 10 * n
            x1, y1 = x0 + 53, y0 + 42
            pieces.append(side_sheet([(x0, y0), (x1, y1), (x1 + 2, y1 - 4), (x0 + 2, y0 - 4)], side, CORE_HALF, 0.08, 0.02))
        for n in range(5):
            x0, x1, y1 = 412 + 18 * n, 478 + 7 * n, 632 - 7 * n
            pieces.append(side_sheet([(x0, 597), (x1, y1), (x1 + 3, y1 - 4), (x0 + 6, 597)], side, CORE_HALF, 0.08, 0.02))
    return pieces


def build_tail():
    """The hood at the back that holds a memory card or a rumble pack."""
    beam = loft([
        [(862, 416, 0.85), (862, 440, 1.5), (888, 540, 1.5), (888, 566, 1.1)],
        [(930, 416, 0.9), (930, 446, 1.55), (930, 540, 1.6), (930, 556, 1.3)],
        [(1010, 418, 1.5), (1010, 450, 2.3), (1010, 545, 2.3), (1010, 562, 2.0)],
        [(1078, 420, 1.6), (1078, 446, 2.5), (1050, 545, 2.5), (1044, 562, 2.0)],
    ], 0.06)
    hood = side_plate(PX, [rounded([
        (1040, 440), (1062, 418), (1096, 386), (1106, 383), (1140, 384), (1150, 392), (1171, 428), (1170, 446),
        (1160, 436), (1148, 420), (1130, 414), (1112, 416), (1096, 430), (1082, 460), (1058, 548), (1040, 548),
    ], (0, 4, 6, 4, 4, 6, 6, 3, 6, 8, 8, 8, 8, 8, 0, 0))], 2.5, 0.12)
    ribs = [side_sheet([(900, y), (1000, y + 2), (1004, y + 5), (900, y + 3)], side, 1.5, 0.12, 0.02, 0.6)
            for side in (LEFT, RIGHT) for y in (446, 458)]
    settle(finish(recenter(join([hood, *ribs, beam])), "tail", SHELL))
    slots = [side_sheet(rounded([(972, 477), (1016, 478), (1016, 499), (972, 498)], (2, 9, 9, 2)), side, 2.28, 0.04, 0.01)
             for side in (LEFT, RIGHT)]
    finish(join(slots), "tail_slots", WINDOW)
    pack = side_plate(PX, [rounded([
        (1060, 440), (1158, 440), (1167, 452), (1168, 522), (1158, 542), (1122, 556), (1040, 554),
    ], (0, 8, 8, 14, 14, 10, 0))], 2.32, 0.22)
    settle(finish(pack, "expansion_pack", SHELL))
    seams = [side_sheet([(1080, 466), (1166, 468), (1166, 470), (1080, 468)], side, 2.31, 0.02, 0.005)
             for side in (LEFT, RIGHT)]
    finish(join(seams), "expansion_pack_seams", SHADE)


def build_muzzle():
    tube = barrel(PX, 192, 532, 1.5, PX.length(98), 0.1)
    carve(tube, barrel(PX, 142, 532, 1.28, 1.8, 0.02))
    finish(recenter(tube), "muzzle", SHELL)
    finish(barrel(PX, 178, 532, 1.3, 0.12, 0.02), "muzzle_lens", WINDOW)
    small = [barrel(PX, 222, 432, 0.55, PX.length(24), 0.08), barrel(PX, 212, 432, 0.42, PX.length(16), 0.08)]
    finish(recenter(join(small)), "upper_tube", SHELL)


def build_grip():
    grip = np.array(PX.outline(smooth_outline([
        (770, 700), (778, 780), (784, 868), (802, 880), (836, 884), (860, 902), (871, 925), (868, 950), (862, 970),
        (882, 1012), (946, 1160), (946, 1172), (1095, 1172), (1160, 1110), (1150, 1086), (1086, 935), (1020, 782),
        (1000, 740), (900, 640), (840, 620), (800, 650),
    ], 2)))
    foot = np.array(PX.outline(rounded([
        (944, 1158), (1056, 1152), (1152, 1095), (1157, 1100), (1171, 1127), (1165, 1136), (1050, 1207), (911, 1206),
        (909, 1196),
    ], (4, 6, 4, 4, 8, 8, 10, 3, 5))))
    panel = np.array(PX.outline(rounded([
        (880, 818), (1000, 820), (1016, 852), (1103, 1040), (1093, 1058), (1090, 1085), (1050, 1117), (990, 1118),
    ], (20, 14, 14, 10, 10, 10, 14, 10))))
    pod = np.array(PX.outline(smooth_outline([
        (812, 612), (822, 596), (870, 590), (893, 598), (935, 640), (1000, 712), (1024, 748), (1031, 764),
        (1022, 779), (960, 772), (896, 765), (890, 738), (868, 704), (838, 682), (800, 682), (808, 650),
    ], 2)))

    def solid(x, y, z):
        depth = np.abs(z)
        handle = intersect(region(grip, x, y), depth - GRIP_HALF, 0.75)
        base = intersect(region(foot, x, y), depth - GRIP_HALF - 0.12, 0.12)
        pad = intersect(region(panel, x, y), depth - GRIP_HALF - 0.05, 0.04)
        # Seen from its front the pod is square at the top, round at the foot.
        down = -((x - POD_TOP[0]) * POD_UP.x + (y - POD_TOP[1]) * POD_UP.y)
        plan = np.hypot(depth, np.maximum(down - 2.6, 0) * 0.85) - POD_HALF
        hood = intersect(region(pod, x, y), plan, 0.18)
        return np.minimum(np.minimum(handle, base), np.minimum(pad, hood))

    low = np.min(np.vstack([grip, foot, pod]), axis=0) - 0.15
    high = np.max(np.vstack([grip, foot, pod]), axis=0) + 0.15
    settle(finish(mesh_field(solid, (*low, -2.25), (*high, 2.25), 0.075, 19_000), "grip", SHELL))
    ribs = []
    for n in range(5):
        x, y = 874 + 12.4 * n, 994 + 28.8 * n
        ribs.append(side_plate(PX, [[(x, y), (x + 38, y - 3), (x + 40, y + 3), (x + 3, y + 7)]], GRIP_HALF - 0.12, 0.05))
    finish(recenter(join(ribs)), "grip_ribs", SHELL)


def build_controls():
    trigger = side_plate(PX, [smooth_outline([
        (670, 716), (684, 735), (697, 762), (702, 792), (697, 820), (676, 836), (680, 841), (706, 831), (724, 810),
        (736, 784), (750, 772), (770, 780), (766, 750), (740, 716),
    ], 1)], 0.5, 0.1)
    finish(trigger, "trigger", TRIGGER)
    for name, x in (("button_b", -1.28), ("button_start", 1.28)):
        ring = on_pod(disc(x, -0.88, 0, 0.56, 0.3, 0.07))
        finish(ring, f"ring_{name}", SHELL)
        finish(on_pod(button(x, -0.88, 0.1, 0.38, 0.24)), name, PURPLE)
    build_cross(0, -2.35, 0.0, 1.22, 0.4, CROSS, rise=0.36)
    for direction in ("up", "down", "left", "right"):
        arm = bpy.data.objects[f"dpad_{direction}"]
        finish(recenter(on_pod(arm)), f"dpad_{direction}", CROSS)
    for text, x, size in (("B", -1.3, 0.34), ("START", 1.3, 0.3)):
        spot = Vector((*POD_TOP, 0)) + POD_RIGHT * x + POD_UP * -1.66 + POD_OUT * 0.02
        print_text(text, f"print_{text.lower()}", *spot, size, SHADE, right=POD_RIGHT, up=POD_UP)


def build_details():
    badges = [side_sheet(box(808, 502, 96, 22, 21), side, BODY_HALF + 0.06, 0.04, 0.01) for side in (LEFT, RIGHT)]
    finish(join(badges), "badges", BLACK)
    windows = [side_sheet(rounded([(682, 365), (706, 343), (789, 345), (791, 367)], 3), side, 0.85, 0.015, 0.004)
               for side in (LEFT, RIGHT)]
    finish(join(windows), "sight_windows", SHADE)
    screws = [side_button(PX, x, y, RIGHT, half, 0.17, 0.02, 0.01) for x, y, half in (
        (300, 440, BODY_HALF), (600, 450, BODY_HALF), (520, 835, CORE_HALF), (1040, 1175, GRIP_HALF + 0.12),
    )]
    finish(join(screws), "screws", BLACK)
    x, y = PX(1098, 1166)
    build_cable(x, y, 0, CABLE, direction=(0.32, -0.947, 0), radius=0.26, ribs=8, length=1.6)


def main():
    start_empty_scene()
    build_body()
    build_tail()
    build_muzzle()
    build_grip()
    build_controls()
    build_details()
    export(output_path(), root="gun")


main()
