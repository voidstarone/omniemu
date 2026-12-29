"""Builds the Nintendo 64 pad and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_n64.py \
        -- Sources/OmniEmu/Resources/pad_n64.usdz

The outline and control positions are traced from a straight-on photo of the
grey NUS-005, in that photo's pixels; depths follow photos of its back. The
maker's wordmark is left off. Units are centimetres.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, finish, output_path, start_empty_scene  # noqa: E402
from nintendokit import (  # noqa: E402
    LEFT, Photo, blend, cable, cap, circle, cross, dpad_arrows, even_shading, flat, label_control, lettering,
    loft, octagon_distance, screw_holes, shapes, srgb, stamp, strokes,
)
from partskit import build_cross, lathe, surface_z  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract,
)

SHELL = ("shell", srgb("#b2b2b4"), 0.5)
SHELL_BACK = ("shell_back", srgb("#aaaaac"), 0.55)
DARK = ("dark", srgb("#55565a"), 0.5)
DARK_INK = ("dark_ink", srgb("#85868a"), 0.5)
WELL = ("well", srgb("#262628"), 0.8)
GROOVE = ("groove", srgb("#6c6c70"), 0.6)
STICK = ("stick", srgb("#d4d4d6"), 0.45)
STICK_RING = ("stick_ring", srgb("#b4b4b7"), 0.5)
RED, RED_INK = ("button_red", srgb("#cb1f2c"), 0.25), ("legend_red", srgb("#7f0f18"), 0.4)
GREEN, GREEN_INK = ("button_green", srgb("#12904a"), 0.25), ("legend_green", srgb("#075a2b"), 0.4)
BLUE, BLUE_INK = ("button_blue", srgb("#1a49b8"), 0.25), ("legend_blue", srgb("#0b2a78"), 0.4)
YELLOW, YELLOW_INK = ("button_yellow", srgb("#ffd012"), 0.25), ("legend_yellow", srgb("#cf9f00"), 0.4)

PHOTO = Photo(origin=(964, 971), pixels_per_cm=115.5)
FACE_Z = 1.2
CUT = 0.18

DPAD_AT = PHOTO.point(396, 625)
STICK_AT = (0.0, PHOTO.point(0, 1041)[1])
STICK_RING_RADIUS, GATE_RADIUS = 1.65, 0.95
C_AT = PHOTO.point(1583, 556)
START_AT = PHOTO.point(970, 676)
# name: (centre, radius, plastic, ink)
BUTTONS = {
    "start": (START_AT, 0.57, RED, RED_INK),
    "b": (PHOTO.point(1317, 662), 0.61, GREEN, GREEN_INK),
    "a": (PHOTO.point(1447, 793), 0.61, BLUE, BLUE_INK),
    "c_up": (PHOTO.point(1581, 451), 0.46, YELLOW, YELLOW_INK),
    "c_left": (PHOTO.point(1475, 554), 0.46, YELLOW, YELLOW_INK),
    "c_right": (PHOTO.point(1692, 558), 0.46, YELLOW, YELLOW_INK),
    "c_down": (PHOTO.point(1585, 660), 0.46, YELLOW, YELLOW_INK),
}

# Left half of the face plate, from the top centre down to the middle grip's
# tip, without the nose, which is cut separately.
FACE_LEFT = [
    (583, 238), (460, 252), (350, 277), (262, 312), (190, 365), (135, 430), (102, 510), (90, 600), (97, 690),
    (130, 765), (190, 830), (270, 880), (360, 915), (470, 936), (560, 942), (625, 962), (668, 1005), (694, 1060),
    (708, 1130), (726, 1240), (755, 1400), (787, 1560), (831, 1720), (867, 1800), (910, 1845),
]
FACE = smooth_curve(PHOTO.points(
    FACE_LEFT + [(964, 1862)] + [(1928 - x, y) for x, y in reversed(FACE_LEFT)]
), steps=6)
NOSE_TOP = PHOTO.points([
    (598, 200), (612, 160), (640, 138), (700, 117), (780, 98), (870, 85), (964, 80), (1058, 85), (1148, 98),
    (1228, 117), (1288, 138), (1316, 160), (1330, 200), (1420, 700), (508, 700),
])

# Right outer grip as loft rows, bottom first.
GRIP = [
    (-4.47, 6.64, 0.12, -2.45, 0.25), (-4.38, 6.64, 0.42, -2.4, 0.55), (-4.1, 6.65, 0.72, -2.25, 0.85),
    (-3.6, 6.66, 0.94, -2.0, 1.08), (-2.7, 6.61, 1.18, -1.65, 1.25), (-1.8, 6.54, 1.4, -1.3, 1.32),
    (-0.8, 6.43, 1.57, -1.0, 1.3), (0.2, 6.32, 1.66, -0.72, 1.25), (1.4, 6.05, 1.75, -0.45, 1.15),
    (2.6, 5.75, 1.75, -0.3, 0.95), (3.6, 5.5, 1.5, -0.2, 0.7),
]

SHOULDER = PHOTO.points([
    (1713, 336), (1713, 303), (1672, 281), (1580, 244), (1455, 226), (1336, 209), (1336, 330), (1500, 350), (1640, 420),
])
PAK_BOTTOM, PAK_BACK = 3.0, -4.3
SCREWS = [(2.9, 2.55), (-2.9, 2.55), (5.7, 1.35), (-5.7, 1.35), (6.6, -2.3), (-6.6, -2.3), (0, -4.2)]


def droop(y):
    """How far the middle grip has fallen away from the player."""
    below = np.maximum(-1.2 - y, 0)
    return 0.1 * below + 0.034 * below**2


def wing_drop(y):
    """The wings fall away toward the top edge, leaving the nose standing."""
    return 0.1 * np.maximum(y - 3.3, 0) ** 2


def front_height(x, y):
    dish = 0.06 * (1 - smoothstep(1.5, 1.72, np.hypot(x - DPAD_AT[0], y - DPAD_AT[1])))
    dimple = 0.08 * (1 - smoothstep(0.7, 0.8, np.hypot(x - START_AT[0], y - START_AT[1])))
    return FACE_Z - droop(y) - 0.006 * x * x - dish - dimple


def back_height(x, y):
    """A hollow behind the stick for the Z trigger, then the round back of
    the middle grip."""
    middle = np.exp(-((x / 1.9) ** 2))
    swell = 0.35 + 0.75 * smoothstep(-0.4, -1.7, y) - 1.1 * smoothstep(-4.0, -8.2, y)
    return -1.25 - droop(y) - middle * swell


def parting_height(x, y):
    """Seam between the shells: it follows each grip's own droop."""
    grip = np.interp(y, [row[0] for row in GRIP], [row[3] for row in GRIP]) + 0.1
    return -0.15 - droop(y) + (grip + 0.15 + droop(y)) * smoothstep(3.2, 4.8, np.abs(x)) * smoothstep(1.5, -1.0, y)


def nose(x, y, z):
    """Raised centre section whose flanks slope down onto the wings."""
    side = np.abs(x) - 2.52 - 0.07 * np.maximum(y - 3.7, 0) - 0.55 * (FACE_Z - np.maximum(z, -0.4))
    edge = np.maximum(flat(lambda u, v: polygon_distance(NOSE_TOP, u, v), x, y), side * 0.88)
    return intersect(intersect(edge, z - front_height(x, y), 0.14), -1.3 - z, 0.3)


def pak_slot(x, y, z):
    """The box for the Controller Pak: open toward the back, with a thumb
    notch in its top wall."""
    roof = flat(lambda u, v: polygon_distance(NOSE_TOP, u, v), x, y)
    wall = np.abs(x) - 2.95 + 0.06 * (z + 1)
    box = intersect(wall, np.maximum(PAK_BOTTOM - y, roof), 0.4)
    return intersect(intersect(box, PAK_BACK - z, 0.1), z)


def pak_opening(x, y, z):
    cavity = np.maximum(np.maximum(np.abs(x) - 2.5, np.abs(y - 5.0) - 1.5), z + 1.5)
    notch = np.maximum(np.hypot(x, z - PAK_BACK) - 1.55, 5.0 - y)
    latch = np.maximum(np.maximum(np.abs(x) - 0.85, y - 4.0), z - PAK_BACK - 0.35)
    return np.minimum(np.minimum(cavity, notch), latch)


def solid(x, y, z):
    edge = flat(lambda u, v: polygon_distance(FACE, u, v), x, y)
    face = intersect(edge, z - (front_height(x, y) - wing_drop(y)), 0.3)
    # The middle grip is round behind, the wings much flatter.
    behind = back_height(x, y) - z
    round_back = smoothstep(0.8, -1.5, y)
    face = intersect(face, behind, 1.05) * round_back + intersect(face, behind, 0.6) * (1 - round_back)
    grips = loft(GRIP, np.abs(x), y, z)
    result = blend(face, grips, 0.18)
    result = np.minimum(result, nose(x, y, z))
    result = blend(result, pak_slot(x, y, z), 0.45)
    return subtract(result, pak_opening(x, y, z), 0.05)


def shoulder(x, y, z):
    edge = flat(lambda u, v: polygon_distance(SHOULDER, np.abs(u), v), x, y)
    return intersect(edge, np.abs(z + 0.6) - 0.5, 0.12)


def z_trigger(x, y, z):
    """Trigger in the hollow, leaning out toward its lower end."""
    side = intersect(np.abs(x) - 0.57, np.abs(y - 0.75) - 0.95, 0.2)
    face = -1.95 - 0.12 * (1.7 - y) - z
    return intersect(intersect(side, face, 0.1), z + 0.9)


def cuts(x, y, z):
    """Shallow openings for the controls, following the face."""
    def openings(u, v):
        holes = [polygon_distance(cross(*DPAD_AT, 1.34, 0.54, 0.12), u, v)]
        holes += [np.hypot(u - cx, v - cy) - radius - 0.055 for (cx, cy), radius, _, _ in BUTTONS.values()]
        return np.minimum.reduce(holes)

    floor = front_height(x, y) - wing_drop(y) - CUT
    shallow = np.maximum(flat(openings, x, y), floor - z)
    stick = np.maximum(np.hypot(x - STICK_AT[0], y - STICK_AT[1]) - STICK_RING_RADIUS - 0.03, 0.2 - z)
    return np.minimum(shallow, stick)


def build_shell():
    low, high = (-8.2, -7.95, -4.5), (8.2, 7.95, 1.4)

    def shell(x, y, z):
        result = subtract(solid(x, y, z), cuts(x, y, z), 0.03)
        result = subtract(result, shoulder(x, y, z) - 0.04, 0.03)
        return subtract(result, z_trigger(x, y, z) - 0.04, 0.03)

    def face(x, y, z):
        return intersect(shell(x, y, z), parting_height(x, y) - z, 0.045)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - parting_height(x, y), 0.045)

    front_part = even_shading(finish(mesh_field(face, low, high, 0.06, 15_500), "body", SHELL))
    back_part = even_shading(finish(mesh_field(back, low, high, 0.07, 7_500), "body_back", SHELL_BACK))
    return front_part, back_part


def line_floors(front):
    """Darkens the floor of the openings so the gaps read as gaps."""
    floors = [circle(*at, radius + 0.045, 32) for at, radius, _, _ in BUTTONS.values()]
    floors.append(cross(*DPAD_AT, 1.33, 0.53, 0.1))
    stamp(shapes(floors), "wells", WELL, front, (0, 0, 0))


def build_buttons(front):
    for name, ((x, y), radius, color, ink) in BUTTONS.items():
        z = surface_z([front], x, y) + CUT
        button = finish(cap(x, y, z, radius, 0.3, 0.05, 0.08, 0.45), f"button_{name}", color)
        if name.startswith("c_"):
            dx, dy = {"up": (0, 1), "down": (0, -1), "left": (-1, 0), "right": (1, 0)}[name[2:]]
            arrow = [(0.0, 0.22), (-0.24, -0.16), (0.24, -0.16)]
            turned = [(u * dy + v * dx, v * dy - u * dx) for u, v in arrow]
            stamp(shapes([turned]), f"legend_{button.name}", ink, button, (x, y, 0))
        elif name == "start":
            label_control("START", button, ink, (x, y, 0), 0.8, 0.32)
        else:
            label_control(name.upper(), button, ink, (x, y, 0), 0.34, 0.52)


def build_face_lines(front):
    """Moulded ring joining the C buttons, its letter, and the A-B link."""
    ring = strokes(circle(*C_AT, 1.1, 72), 0.05, closed=True)
    lines = [
        mark for mark in ring
        if all(np.hypot(mark[0][0] - x, mark[0][1] - y) > r + 0.08 for (x, y), r, _, _ in BUTTONS.values())
    ]
    b, a = np.array(BUTTONS["b"][0]), np.array(BUTTONS["a"][0])
    middle, reach = (a + b) / 2, (a - b) * 0.12
    lines += strokes([tuple(middle - reach), tuple(middle + reach)], 0.05)
    stamp(shapes(lines), "face_lines", GROOVE, front, (0, 0, 0))
    stamp(lettering("C", 0.27, 0.52), "print_c", GROOVE, front, (*C_AT, 0))


def build_dpad(front):
    cx, cy = DPAD_AT
    base = surface_z([front], cx, cy) + CUT
    build_cross(cx, cy, base, 1.26, 0.45, DARK, rise=0.34)
    dpad_arrows(cx, cy, 0.84, 0.44, DARK_INK)
    hub = [(0.24, -0.1), (0.24, 0.0), (0.18, -0.012), (0.1, -0.028), (0.01, -0.035)]
    finish(lathe(hub, cx, cy, base + 0.27), "dpad_hub", DARK)


def build_stick():
    """Dark cone with the octagonal gate, and the tall ringed stick."""
    cx, cy = STICK_AT

    def ring(x, y, z):
        away = np.hypot(x - cx, y - cy)
        top = z - FACE_Z - 0.02 - 0.32 * (STICK_RING_RADIUS - away)
        cone = intersect(intersect(away - STICK_RING_RADIUS, top, 0.06), 0.3 - z)
        gate = octagon_distance(x - cx, y - cy, GATE_RADIUS + 0.12 * (z - FACE_Z))
        return subtract(cone, np.maximum(gate, 0.45 - z), 0.03)

    low, high = (cx - 1.8, cy - 1.8, 0.1), (cx + 1.8, cy + 1.8, 1.7)
    even_shading(finish(mesh_field(ring, low, high, 0.04, 3_500), "stick_gate", DARK))
    profile = [
        (0.5, 0.42), (0.34, 0.62), (0.26, 1.0), (0.24, 2.05), (0.36, 2.2), (0.66, 2.28), (0.76, 2.36), (0.77, 2.44),
        (0.73, 2.51), (0.64, 2.53), (0.61, 2.49), (0.55, 2.49), (0.52, 2.53), (0.46, 2.53), (0.43, 2.49),
        (0.37, 2.49), (0.34, 2.53), (0.28, 2.53), (0.25, 2.49), (0.19, 2.49), (0.16, 2.53), (0.08, 2.52), (0.05, 2.45),
    ]
    stick = finish(lathe(profile, cx, cy, 0), "stick", STICK)
    rings = [mark for radius in (0.58, 0.4, 0.22) for mark in strokes(circle(cx, cy, radius, 40), 0.03, closed=True)]
    stamp(shapes(rings), "legend_stick", STICK_RING, stick, (0, 0, 0))


def build_shoulders():
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        low = (min(side * 3.1, side * 6.7), 4.5, -1.5)
        high = (max(side * 3.1, side * 6.7), 6.8, 0.0)
        part = finish(mesh_field(shoulder, low, high, 0.045, 2_500), f"shoulder_{suffix}", DARK)
        label_control(letter, part, DARK_INK, (side * 4.6, 0, -0.6), 0.26, 0.46, up=(0, 0, -1))


def build_back(back):
    trigger = mesh_field(z_trigger, (-0.8, -0.4, -2.5), (0.8, 1.9, -0.8), 0.04, 2_500)
    trigger = finish(trigger, "button_z", DARK)
    label_control("Z", trigger, DARK_INK, (0, 0.85, 0), 0.34, 0.55, right=LEFT)
    screw_holes(SCREWS, 0.17, WELL, back)


def main():
    start_empty_scene()
    front, back = build_shell()
    line_floors(front)
    build_face_lines(front)
    build_buttons(front)
    build_dpad(front)
    build_stick()
    build_shoulders()
    build_back(back)
    finish(cable(-0.2, 7.55, -0.3, 0.24, 0.9, -0.3), "cable", WELL)
    export(output_path(), root="pad")


main()
