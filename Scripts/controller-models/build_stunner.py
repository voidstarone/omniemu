"""Builds the Sega Stunner (Virtua Gun) of the Saturn and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_stunner.py \
        -- Sources/OmniEmu/Resources/gun_stunner.usdz

Outlines are traced from a photo of the American gun's left side, in that
photo's pixels; `PX` turns them into centimetres. The right side follows a
photo of the Japanese gun. The gun points along -x with its left side toward
the viewer (+z). The moulded and printed names are left off.
"""

import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import LEFT, RIGHT, barrel, side_button, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    apply_modifiers, at, bevel, export, finish, join, output_path, start_empty_scene,
)
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from segakit import build_cable  # noqa: E402
from tracekit import Trace, plate, recenter, region, rounded, settle  # noqa: E402

SHELL = ("shell", (0.86, 0.11, 0.03), 0.45)
CONTROL = ("control", (0.012, 0.012, 0.014), 0.35)
BLACK = ("black", (0.01, 0.01, 0.012), 0.6)

# The gun is about 25 cm long.
PX = Trace((478, 330), 37)

LUG_HALF = 1.6
FRAME_HALF = 1.3
GRIP_HALF = 1.6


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


def side_sheet(outline, side, surface, thickness, edge):
    """A traced sheet standing `thickness` proud of a side wall, sunk a
    little into it."""
    depth = thickness + 0.3
    outward = surface + thickness if side > 0 else -surface + 0.3
    return recenter(plate([PX.outline(outline)], outward, depth, edge))


def build_grip():
    """The grip is one soft pillow with a raised panel on either side."""
    outline = np.array(PX.outline(smooth_outline([
        (672, 424), (692, 392), (690, 330), (695, 300), (740, 268), (788, 254), (812, 250), (824, 264),
        (827, 320), (836, 358), (872, 402), (908, 455), (932, 525), (937, 580), (937, 624), (860, 648),
        (846, 672), (762, 708), (746, 700), (751, 655), (741, 570), (728, 480), (716, 452), (690, 430),
    ], 2)))
    panel = np.array(PX.outline(smooth_outline([
        (702, 312), (745, 280), (786, 272), (802, 290), (806, 345), (846, 395), (884, 450), (908, 530),
        (912, 604), (778, 646), (764, 560), (752, 480), (734, 440), (704, 402),
    ], 2)))
    (seam_x, seam_y), (end_x, end_y) = PX(746, 657), PX(940, 594)
    slope = (end_y - seam_y) / (end_x - seam_x)

    def solid(x, y, z):
        shell = intersect(region(outline, x, y), np.abs(z) - GRIP_HALF + 0.06, 0.8)
        raised = intersect(region(panel, x, y), np.abs(z) - GRIP_HALF, 0.05)
        # The cap at the foot is set off by a fine groove.
        groove = np.abs(y - seam_y - slope * (x - seam_x)) - 0.05
        return subtract(np.minimum(shell, raised), intersect(groove, 1.2 - np.abs(z)))

    low, high = outline.min(axis=0) - 0.15, outline.max(axis=0) + 0.15
    settle(finish(
        mesh_field(solid, (*low, -GRIP_HALF - 0.15), (*high, GRIP_HALF + 0.15), 0.05, 18_000), "grip", SHELL
    ))


def build_body():
    top = loft([
        [(82, 142, 0.6), (74, 172, 1.2), (74, 200, 1.2), (74, 232, 1.2)],
        [(92, 127, 0.7), (92, 172, 1.35), (92, 200, 1.35), (92, 232, 1.35)],
        [(612, 125, 0.7), (612, 172, 1.35), (612, 200, 1.35), (612, 232, 1.35)],
    ], 0.05)
    slope = loft([
        [(112, 195, 1.25), (112, 214, 1.38), (112, 246, 1.4), (112, 262, 1.3)],
        [(170, 172, 1.36), (170, 214, 1.42), (170, 256, 1.45), (170, 262, 1.3)],
        [(458, 172, 1.36), (458, 214, 1.42), (458, 256, 1.45), (458, 262, 1.3)],
    ], 0.03)
    lug = loft([
        [(64, 254, LUG_HALF), (58, 288, LUG_HALF), (54, 318, LUG_HALF), (80, 366, 0.9)],
        [(108, 254, LUG_HALF), (108, 288, LUG_HALF), (108, 320, LUG_HALF), (108, 372, 0.9)],
        [(456, 254, LUG_HALF), (456, 288, LUG_HALF), (456, 320, LUG_HALF), (456, 372, 0.9)],
    ], 0.05)
    shoulder = loft([
        [(70, 253, 1.4), (70, 254, 1.45), (70, 255, 1.58), (70, 262, 1.58)],
        [(150, 214, 1.42), (150, 216, 1.43), (150, 255, 1.58), (150, 262, 1.58)],
        [(456, 214, 1.42), (456, 216, 1.43), (456, 255, 1.58), (456, 262, 1.58)],
    ], 0.01)
    for y in (276, 305):
        for side in (LEFT, RIGHT):
            carve(lug, side_plate(
                PX, [rounded([(30, y - 7), (420, y - 7), (420, y + 7), (30, y + 7)], (0, 6, 6, 0))],
                0.14, 0.03, side * LUG_HALF,
            ))
        # The grooves run out in notches in the front edge.
        carve(lug, side_plate(PX, [[(40, y - 8), (62, y - 5), (72, y + 3), (62, y + 7), (40, y + 7)]], 2, 0.02))
    front_sight = side_plate(PX, [[(84, 142), (95, 117), (161, 116), (170, 134), (170, 150), (84, 150)]], 0.5, 0.05)
    rail = loft([
        [(604, 126, 0.75), (604, 172, 1.44), (604, 188, 1.46), (604, 200, 1.46)],
        [(612, 113, 0.75), (612, 172, 1.46), (612, 190, 1.48), (612, 202, 1.48)],
        [(758, 115, 0.75), (758, 172, 1.46), (758, 190, 1.48), (758, 202, 1.48)],
        [(768, 142, 0.75), (771, 172, 1.4), (770, 190, 1.42), (768, 202, 1.42)],
    ], 0.05)
    rear_sight = side_plate(PX, [[(620, 120), (627, 106), (700, 106), (712, 118)]], 0.62, 0.05)
    cover = side_plate(PX, [rounded([
        (418, 147), (650, 147), (652, 197), (606, 201), (470, 212), (404, 200), (385, 188), (392, 170), (402, 154),
    ], 6)], 1.56, 0.09)
    neck = side_plate(PX, [[(764, 150), (782, 150), (790, 240), (776, 240)]], 0.95, 0.05)
    hammer = loft([
        [(772, 134, 0.75), (772, 160, 1.45), (772, 205, 1.45), (786, 250, 0.7)],
        [(781, 115, 0.75), (781, 160, 1.5), (781, 205, 1.5), (790, 250, 0.7)],
        [(802, 116, 0.75), (818, 160, 1.45), (818, 205, 1.45), (812, 248, 0.7)],
        [(826, 150, 0.7), (839, 172, 1.2), (838, 196, 1.2), (828, 222, 0.7)],
    ], 0.06)
    pieces = [front_sight, rear_sight, rail, cover, neck, hammer, slope, shoulder, lug, *build_frame(), top]
    settle(finish(recenter(join(pieces)), "body", SHELL))


def build_frame():
    guard = smooth_outline([
        (512, 346), (572, 346), (592, 330), (650, 329), (668, 344), (667, 398), (628, 424), (600, 426),
        (530, 415), (506, 396), (496, 370), (500, 350),
    ], 1)
    frame = side_plate(PX, [rounded([
        (456, 212), (672, 200), (700, 200), (768, 204), (782, 250), (788, 262), (740, 280), (700, 312), (700, 392),
        (676, 420), (650, 432), (626, 455), (600, 458), (470, 441), (459, 426),
    ], 8), guard], FRAME_HALF, 0.07)
    upper = side_plate(PX, [rounded([(456, 210), (678, 200), (678, 322), (456, 322)], 4)], 1.5, 0.08)
    drum = barrel(PX, 563, 242, 1.85, PX.length(176), 0.08)
    rear_ring = barrel(PX, 664, 238, 1.62, PX.length(26), 0.06)
    pieces = [frame, upper, drum, rear_ring]
    for side in (LEFT, RIGHT):
        pieces.append(side_sheet(
            rounded([(590, 196), (632, 196), (632, 258), (590, 258)], (0, 0, 12, 12)), side, 1.82, 0.07, 0.04,
        ))
        pieces.append(side_sheet(smooth_outline([
            (684, 216), (742, 217), (768, 240), (766, 258), (750, 263), (690, 240),
        ], 1), side, FRAME_HALF, 0.1, 0.05))
    # A flat plate covers the drum's right side.
    pieces.append(side_sheet(rounded([(478, 194), (640, 194), (640, 306), (478, 306)], 7), RIGHT, 1.8, 0.14, 0.05))
    return pieces


def build_muzzle():
    tube = barrel(PX, 68, 235, 1.14, PX.length(100), 0.12)
    carve(tube, barrel(PX, 12, 235, 0.8, 1.6, 0.02))
    finish(recenter(tube), "muzzle", SHELL)
    finish(barrel(PX, 40, 235, 0.82, 0.1, 0.02), "muzzle_lens", BLACK)
    small = barrel(PX, 84, 164, 0.72, PX.length(40), 0.08)
    carve(small, barrel(PX, 62, 164, 0.42, 1.0, 0.02))
    finish(recenter(small), "upper_tube", SHELL)
    finish(barrel(PX, 78, 164, 0.44, 0.1, 0.02), "upper_tube_hole", BLACK)


def build_controls():
    trigger = side_plate(PX, [smooth_outline([
        (590, 326), (604, 344), (616, 366), (620, 390), (612, 410), (618, 415), (638, 407), (642, 385),
        (648, 366), (664, 362), (668, 348), (660, 326),
    ], 1)], 0.45, 0.1)
    finish(trigger, "trigger", CONTROL)
    finish(side_button(PX, 161, 279, LEFT, LUG_HALF, 0.6, 0.22, 0.07), "button_start", CONTROL)


def build_details():
    screws = [side_button(PX, x, y, RIGHT, half, 0.17, 0.02, 0.01) for x, y, half in (
        (110, 200, 1.36), (385, 140, 0.95), (738, 178, 1.48), (480, 420, FRAME_HALF), (905, 600, 1.35),
    )]
    finish(join(screws), "screws", BLACK)
    x, y = PX(880, 645)
    build_cable(x, y, 0, BLACK, direction=(0.12, -1, 0), radius=0.24, ribs=7, length=1.3)


def main():
    start_empty_scene()
    build_body()
    build_grip()
    build_muzzle()
    build_controls()
    build_details()
    export(output_path(), root="gun")


main()
