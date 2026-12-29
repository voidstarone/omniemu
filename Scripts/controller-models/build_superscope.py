"""Builds the Super Scope light gun of the Super NES and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_superscope.py \
        -- Sources/OmniEmu/Resources/gun_superscope.usdz

Outlines are traced from a straight-on photo of the gun's left side, 1280
pixels wide; the sight comes from a photo of the other side, mirrored and
fitted to the first. Most of the body is one long tube, so its parts are that
tube cut to the traced outlines. Scale: the real gun is about 58 cm long. The
logos are left off.
"""

import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gunkit import barrel, side_plate, smooth_outline  # noqa: E402
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, apply_modifiers, at, bevel, disc, ellipsoid, export, finish, join,
    output_path, start_empty_scene,
)
from tracekit import Trace, arc, plate, recenter, rounded  # noqa: E402

LIGHT = ("light", (0.67, 0.67, 0.66), 0.5)
LINE = ("line", (0.32, 0.32, 0.33), 0.6)
GREY = ("grey", (0.36, 0.35, 0.39), 0.5)
GREY_LINE = ("grey_line", (0.2, 0.195, 0.215), 0.6)
STICKER = ("sticker", (0.5, 0.49, 0.54), 0.5)
DARK = ("dark", (0.095, 0.092, 0.095), 0.55)
DARK_PRINT = ("dark_print", (0.2, 0.2, 0.2), 0.5)
EYECUP = ("eyecup", (0.04, 0.038, 0.038), 0.7)
ORANGE = ("orange", (0.93, 0.07, 0.008), 0.35)
PURPLE = ("purple", (0.13, 0.09, 0.58), 0.3)
PAUSE = ("pause", (0.42, 0.42, 0.44), 0.4)
BLACK = ("black", (0.008, 0.008, 0.009), 0.4)
FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"

PIXELS_PER_CM = 20.2
TRACE = Trace((640, 240), PIXELS_PER_CM)

# The tube's middle line and radii, in pixels.
AXIS = 191
TUBE, SHELL, PANEL = 57, 58.2, 50.5

SHELL_OUTLINE = [
    (178, 110), (178, 158), (182, 166), (190, 171), (422, 210), (434, 209), (448, 201), (606, 201),
    (616, 204), (651, 243), (651, 270), (1030, 270), (1078, 246), (1185, 211), (1221, 199), (1227, 193),
    (1227, 185), (1208, 150), (1199, 142), (1186, 139.5), (862, 134), (854, 141), (775, 166),
    (633, 166), (598, 134), (597, 110),
]
STOCK = [
    (648, 215), (648, 252), (704, 272), (712, 272), (725, 258), (815, 269), (829, 274), (836, 283),
    (836, 295), (832, 305), (813, 333), (814, 337), (846, 369), (852, 370), (1010, 317), (1016, 311),
    (1031, 260), (1085, 243), (1085, 215),
]
SHOULDER_REST = [
    (838, 405), (838, 398), (844, 394), (1006, 343), (1040, 331), (1168, 331), (1177, 335), (1204, 360),
    (1206, 370), (1202, 377), (1194, 380), (1070, 379), (1026, 387), (976, 405), (936, 430), (905, 459),
    (893, 471), (883, 474), (876, 470),
]
EMITTER_BOX = [
    (68, 170), (68, 106), (71, 104), (177, 104), (198, 107), (212, 113), (226, 123), (242, 137), (242, 170),
]
GRIP_COLLAR = [
    (139, 225), (139, 239), (146, 263), (152, 268), (190, 266), (219, 270), (247, 281), (270, 300),
    (284, 311), (287, 307), (274, 262), (275, 240), (270, 225),
]
GRIP = [
    (172, 255), (179, 293), (213, 293), (224, 301), (229, 314), (252, 397), (250, 410), (240, 419),
    (217, 428), (227, 460), (232, 469), (243, 474.6), (306, 474.6), (318, 467), (323, 453), (286, 311),
    (270, 255),
]
GRIP_INSERT = [(183, 285), (215, 285), (232, 301), (257, 397), (252, 420), (222, 434)]
SIGHT_RAIL = [
    (194, 151), (194, 137), (204, 129), (272, 117), (275, 110), (303, 115), (313, 121), (407, 120),
    (417, 115), (514, 106), (514, 101), (541, 100), (556, 95), (640, 95), (648, 101), (644, 113),
    (603, 131), (590, 128), (571, 137), (571, 151),
]
SIGHT_POST = [
    (150, 82), (190, 82), (221, 101), (251, 111), (275, 115), (275, 135), (222, 135), (179, 101),
]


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


def tube(radius, start, end, edge=0.01):
    """A length of the main tube; radius and ends in pixels."""
    return barrel(TRACE, (start + end) / 2, AXIS, radius / PIXELS_PER_CM, (end - start) / PIXELS_PER_CM, edge)


def wrapped(outline, radius):
    """The part of a tube inside a side outline, on both sides of the gun."""
    xs = [x for x, _ in outline]
    return combine(tube(radius, min(xs) - 5, max(xs) + 5), [across(outline, 4, 0)], "INTERSECT")


def seen_from_top(cx, half_length, half_width, radius, center_z=0.0):
    """The top of a tube inside a pill shape drawn on it from above. Lengths
    are along the gun, in pixels; widths across it, in centimetres."""
    x = TRACE(cx, 0)[0]
    length = half_length / PIXELS_PER_CM
    corner = min(length, half_width) * 0.98
    pill = [
        (px + sx * (length - corner), py + sy * (half_width - corner))
        for (sx, sy, start) in ((1, 1, 0), (-1, 1, 90), (-1, -1, 180), (1, -1, 270))
        for px, py in arc(0, 0, corner, start, start + 90, 8)
    ]
    prism = plate([pill], 0, 4)
    prism.matrix_world = Matrix.Translation(at(x, TRACE(0, AXIS)[1] + 2.2, center_z))
    return combine(tube(radius, cx - half_length - 5, cx + half_length + 5), [prism], "INTERSECT")


def ribbon(points, width):
    """A line of the given width as an outline, all in pixels."""
    sides = ([], [])
    for index, (x, y) in enumerate(points):
        ax, ay = points[max(index - 1, 0)]
        bx, by = points[min(index + 1, len(points) - 1)]
        length = math.hypot(bx - ax, by - ay)
        nx, ny = -(by - ay) / length * width / 2, (bx - ax) / length * width / 2
        sides[0].append((x + nx, y + ny))
        sides[1].append((x - nx, y - ny))
    return sides[0] + sides[1][::-1]


def build_tube():
    slant = [(62, 120), (68, 141), (72, 152), (109, 252), (700, 252), (700, 215), (600, 190), (590, 120)]
    outer = combine(tube(TUBE, 60, 660), [across(slant, 4, 0)], "INTERSECT")
    combine(outer, [tube(50, 40, 150)], "DIFFERENCE")
    window = across([(66, 109), (72, 109), (72, 133), (66, 133)], 1.05, 0.02)
    box = combine(across(EMITTER_BOX, 1.7, 0.14), [tube(50, 40, 150)], "DIFFERENCE")
    finish(recenter(join([box, outer])), "tube", GREY)
    finish(window, "emitter_window", BLACK)
    glass = across([(65.5, 112), (67, 112), (67, 130), (65.5, 130)], 0.9, 0.02)
    finish(glass, "emitter_lens", EYECUP)

    rim = [(54, 137), (59, 158), (68, 184), (83, 219), (97, 250), (111, 250), (72, 152), (66, 137)]
    ring = combine(tube(58, 40, 140), [across(rim, 4, 0)], "INTERSECT")
    funnel = combine(tube(50.5, 50, 150), [across([(62, 120), (68, 141), (109, 252), (170, 252), (170, 120)], 4, 0)], "INTERSECT")
    x, y = TRACE(40, AXIS)
    bpy.ops.mesh.primitive_cone_add(vertices=64, radius1=56 / PIXELS_PER_CM, radius2=33 / PIXELS_PER_CM, depth=105 / PIXELS_PER_CM)
    bore = bpy.context.object
    bore.matrix_world = Matrix.Translation(at(x + 52.5 / PIXELS_PER_CM, y, 0)) @ Matrix.Rotation(math.pi / 2, 4, "Y")
    muzzle = combine(ring, [funnel], "UNION")
    combine(muzzle, [bore], "DIFFERENCE")
    finish(recenter(muzzle), "muzzle", ORANGE)
    finish(tube(36, 141, 146), "muzzle_lens", BLACK)


def build_shell():
    shell = wrapped(SHELL_OUTLINE, SHELL)
    bevel(shell, 0.05, 2)
    stock = across(STOCK, 1.6, 0.16)
    clips = [
        wrapped([(x, 143), (x + 41, 143), (x + 41, 170), (x, 170)], 61) for x in (257, 512)
    ]
    finish(recenter(join([stock, *clips, shell])), "body", LIGHT)

    lines = [wrapped(ribbon(points, 1.1), SHELL + 0.35) for points in (
        [(612, 148), (652, 203), (660, 209), (738, 209), (748, 205), (775, 178), (790, 170), (853, 147)],
        [(462, 184), (462, 146), (465, 144), (486, 144), (489, 146), (489, 184)],
        *(
            [(x, 148), (x, 160), (x + 3, 165), (x + 10, 165), (x + 13, 160), (x + 13, 148)]
            for x in range(1035, 1140, 24)
        ),
        *([(x, 192), (x + 6, 183)] for x in (1190, 1199, 1208)),
        [(260, 162), (295, 162)], [(515, 162), (550, 162)], [(650, 243), (1080, 243)],
    )]
    face = [
        across(ribbon(points, 0.9), 1.612, 0) for points in (
            [(866, 250), (1006, 250), (1011, 253), (1008, 258), (866, 301), (864, 298), (864, 252), (866, 250)],
            [(1022, 273), (880, 321), (869, 327), (869, 333), (875, 335), (1018, 293)],
            [(1014, 299), (882, 341), (874, 347), (874, 351)],
        )
    ]
    finish(join([*lines, *face]), "body_lines", LINE)
    finish(wrapped([(897, 172), (1099, 173), (1098, 215), (897, 213)], SHELL + 0.4), "label", STICKER)
    finish(wrapped([(942, 205), (1053, 205.5), (1053, 209.5), (942, 209)], SHELL + 0.8), "label_bar", LINE)


def build_rest():
    post = across([(857, 310), (1004, 310), (1004, 350), (860, 396)], 1.15, 0.06)
    rest = across(rounded(SHOULDER_REST, 8, 3), 1.55, 0.42)
    finish(recenter(join([post, rest])), "shoulder_rest", DARK)


def build_grip():
    collar = across(rounded(GRIP_COLLAR, 5, 3), 1.55, 0.12)
    handle = across(rounded(GRIP, 9, 3), 1.4, 0.3)
    finish(recenter(join([collar, handle])), "grip", GREY)

    ribs = []
    for index in range(22):
        # Down the slanted front of the grip, each rib rising to the back.
        t = (index + 0.5) / 22
        x, y = 184 + 37 * t, 297 + 129 * t
        ribs.append(across([(x, y - 2.1), (x + 34, y - 9), (x + 34, y - 4.8), (x, y + 2.1)], 1.39, 0.05))
    core = across([(188, 285), (215, 285), (232, 301), (257, 397), (252, 420), (226, 434)], 1.3, 0.25)
    finish(recenter(join([*ribs, core])), "grip_pad", DARK)

    ridges = []
    for index in range(10):
        x, y = 261 + index * 2.5, 345 + index * 8.6
        ridges.append(across([(x, y), (x + 32.8, y - 9), (x + 33.2, y - 7.8), (x, y + 1.2)], 1.415, 0))
    finish(join(ridges), "grip_ridges", GREY_LINE)

    x, y = TRACE(280.5, 284)
    back = Vector((0.961, 0.275, 0))
    finish(disc(x, y, 0, 0.6, 0.2, 0.05, normal=back), "ring_cursor", BLACK)
    finish(disc(x + 0.12, y + 0.034, 0, 0.45, 0.62, 0.12, normal=back), "button_cursor", DARK)


def label_on_panel(text, x, angle, size):
    """Text on the panel's side, read toward the top as on the real gun."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    obj.data.font = bpy.data.fonts.load(FONT, check_existing=True)
    obj.data.extrude = 0.02
    obj.data.resolution_u = 2
    obj.data.align_x = "LEFT"
    obj.data.align_y = "CENTER"
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    out = Vector((0, math.cos(angle), math.sin(angle)))
    forward, right = Vector((-1, 0, 0)), Vector((0, math.sin(angle), -math.cos(angle)))
    cx, cy = TRACE(x, AXIS)
    middle = Vector((cx, cy, 0)) + out * (PANEL / PIXELS_PER_CM) - right * (size * len(text) * 0.33)
    turn = Matrix((right, forward, out)).transposed().to_4x4()
    obj.matrix_world = MODEL_TO_BLENDER @ Matrix.Translation(middle) @ turn
    return obj


def build_top_controls():
    panel = tube(PANEL, 596, 866)
    combine(panel, [seen_from_top(818, 20, 1.2, PANEL + 6)], "DIFFERENCE")
    finish(panel, "panel", DARK)
    finish(tube(46, 780, 850), "switch_well", BLACK)

    fire = ellipsoid((*TRACE(701.5, 146), 0), (18.5 / PIXELS_PER_CM, 0.6, 1.1))
    finish(fire, "button_fire", PURPLE)

    rim = seen_from_top(761.5, 13.5, 1.3, 53.2)
    bevel(rim, 0.04, 2)
    finish(recenter(rim), "ring_pause", DARK)
    pause = seen_from_top(761.5, 8.5, 1.02, 55.6)
    bevel(pause, 0.09, 3)
    finish(recenter(pause), "button_pause", PAUSE)

    slider = seen_from_top(824, 13, 1.08, 49.8)
    paddle = seen_from_top(815.5, 3.6, 0.95, 54.5)
    for part in (slider, paddle):
        bevel(part, 0.04, 2)
    finish(recenter(join([slider, paddle])), "switch_turbo", GREY)
    words = [label_on_panel(*word) for word in (
        ("TURBO", 804, 0.67, 0.19), ("ON", 813, 0.58, 0.19), ("OFF", 821, 0.59, 0.19),
    )]
    finish(join(words), "panel_labels", DARK_PRINT)


def build_sight():
    def ring(x, radius, width, edge=0.04, y=69):
        return barrel(TRACE, x, y, radius / PIXELS_PER_CM, width / PIXELS_PER_CM, edge)

    # The scope's cradle: the lower half of a sleeve, on top of the long rail.
    sleeve = ring(600, 34.5, 70)
    combine(sleeve, [across([(550, 20), (650, 20), (650, 66), (550, 66)], 3, 0)], "DIFFERENCE")
    rail = across(SIGHT_RAIL, 1.45, 0.3)
    finish(recenter(join([sleeve, rail])), "sight_rail", LIGHT)
    marks = [across(ribbon([(x, 125), (x, 137)], 1.2), 1.46, 0) for x in (238, 246, 254, 452, 460, 468)]
    marks += [across(ribbon(points, 1.0), 1.46, 0) for points in (
        [(306, 124), (318, 142), (392, 142), (408, 124)],
    )]
    finish(join(marks), "sight_marks", LINE)

    scope = ring(599, 32, 196)
    combine(scope, [ring(505, 28.5, 40)], "DIFFERENCE")
    finish(scope, "sight_scope", GREY)
    finish(ring(524, 28.6, 2), "sight_lens", BLACK)
    x, y = TRACE(723, 69)
    bpy.ops.mesh.primitive_cone_add(vertices=64, radius1=33 / PIXELS_PER_CM, radius2=39 / PIXELS_PER_CM, depth=54 / PIXELS_PER_CM)
    cone = bpy.context.object
    cone.matrix_world = Matrix.Translation(at(x, y, 0)) @ Matrix.Rotation(math.pi / 2, 4, "Y")
    cup = combine(cone, [ring(752, 46.5, 7, 0.08)], "UNION")
    combine(cup, [ring(752, 34, 30, 0.02)], "DIFFERENCE")
    finish(recenter(cup), "sight_eyecup", EYECUP)
    finish(ring(736, 6, 3, 0.02), "sight_peephole", BLACK)

    post = across(smooth_outline(SIGHT_POST, 1), 0.3, 0.05)
    bead = barrel(TRACE, 165.5, 77, 0.32, 45 / PIXELS_PER_CM, 0.06)
    finish(recenter(join([post, bead])), "sight_post", DARK)


def main():
    start_empty_scene()
    build_tube()
    build_shell()
    build_rest()
    build_grip()
    build_top_controls()
    build_sight()
    export(output_path(), root="gun")


main()
