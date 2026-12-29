"""Builds the Atari Lynx (first model) handheld and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_lynx.py \
        -- Sources/OmniEmu/Resources/pad_lynx.usdz

The face is traced from a straight-on photo, in that photo's pixels; `px`
turns them into centimetres using the 27.3 cm width. Depths come from photos
of the edges and back. Logos are left off. Object names are the contract with
the app.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import (  # noqa: E402
    GLOSS_BLACK, RUBBER, SCREW, box, printed, rounded_rect,
)
from mathutils import Vector  # noqa: E402
from modelkit import disc, export, finish, join, output_path, start_empty_scene  # noqa: E402
from partskit import build_cross, button, lathe, surface_z  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve, subtract  # noqa: E402

GRAY = ("shell_gray", (0.085, 0.087, 0.09), 0.6)
GLASS = ("glass", (0.006, 0.006, 0.007), 0.12)
LCD = ("lcd", (0.03, 0.032, 0.033), 0.2)
METAL = ("metal", (0.45, 0.44, 0.4), 0.35)
LABEL_PLATE = ("label_plate", (0.03, 0.03, 0.032), 0.5)
ORANGE = ("legend_orange", (0.85, 0.36, 0.02), 0.5)
WHITE = ("legend_white", (0.7, 0.72, 0.73), 0.5)

PIXELS_PER_CM = 68.9
ORIGIN = (958, 402)

# One quarter of the outline, in pixels from the centre; the handheld is
# symmetrical both ways.
END_CURVE = [
    (403, 352), (480, 358), (560, 365), (640, 372), (718, 379), (768, 377), (808, 359), (843, 324),
    (878, 268), (903, 208), (923, 140), (936, 65), (940, 0),
]
SEAM_Z, SEAM = 0.0, 0.05
BACK, HUMP_BACK = -1.65, -3.0
PANEL = (473, 57, 1512, 735)
BEZEL = (597, 117, 1390, 664)
POWER_NOTCH = (560, 305, 690, 470)
PANEL_RISE, BEZEL_RISE = 0.07, 0.27
FLAT_HALF, END_SLOPE = 4.0, 0.045

DPAD = (347, 391)
DPAD_RING = 2.29
FIRE_BUTTONS = {
    "button_b_upper": (1615, 157), "button_a_upper": (1745, 137),
    "button_b_lower": (1613, 636), "button_a_lower": (1744, 656),
}
CAPSULES = {
    "button_option1": (1453, 292), "button_pause": (1453, 395), "button_option2": (1453, 498),
    "power_on": (639, 339), "power_off": (639, 441),
}
# text: centre, height in cm, turned upside down for left-handed play
FACE_TEXT = [
    ("B", (1571, 104), 0.33, False), ("A", (1697, 86), 0.33, False),
    ("B", (1569, 697), 0.33, True), ("A", (1698, 719), 0.33, True),
    ("OPTION 1", (1456, 258), 0.3, False), ("RESTART", (1456, 342), 0.3, False),
    ("FLIP", (1438, 445), 0.3, False), ("OPTION 2", (1457, 528), 0.3, False),
    ("ON", (539, 339), 0.3, False), ("OFF", (541, 441), 0.3, False),
]
FACE_LINES = [
    [(1490, 261), (1502, 261), (1502, 291), (1496, 291)],
    [(1412, 292), (1409, 292), (1409, 341), (1418, 341)],
    [(1418, 348), (1409, 348), (1409, 391), (1412, 391)],
    [(1412, 399), (1409, 399), (1409, 443), (1418, 443)],
    [(1418, 450), (1409, 450), (1409, 497), (1412, 497)],
    [(1496, 498), (1502, 498), (1502, 528), (1497, 528)],
    [(1495, 391), (1495, 400)], [(1500, 391), (1500, 400)],
    [(566, 339), (581, 339)], [(565, 441), (580, 441)],
]


def px(x, y):
    return (x - ORIGIN[0]) / PIXELS_PER_CM, (ORIGIN[1] - y) / PIXELS_PER_CM


def cm(pixels):
    return pixels / PIXELS_PER_CM


def outline_polygon():
    quarter = [(cm(x), cm(y)) for x, y in END_CURVE]
    # Lead-in points keep the curve straight where it meets the middle.
    quarter = [(2.5, MIDDLE_HALF), (4.2, MIDDLE_HALF)] + quarter
    right = quarter + [(x, -y) for x, y in reversed(quarter[:-1])]
    steps = 4
    right = smooth_curve(right, steps)[steps : steps * (len(right) - 2) + 1]
    return np.concatenate([right, -right])


MIDDLE_HALF = cm(346)
OUTLINE = outline_polygon()


def front_height(x):
    """The face falls away gently either side of the screen."""
    return 1.5 - END_SLOPE * np.maximum(np.abs(x) - FLAT_HALF, 0)


def region(x, y, corners, radius=0.04):
    (left, top), (right, bottom) = px(*corners[:2]), px(*corners[2:])
    return rounded_rect(x - (left + right) / 2, y - (top + bottom) / 2, (right - left) / 2, (top - bottom) / 2, radius)


def shell(x, y, z):
    outline = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]
    outline = np.maximum(outline, np.where(np.abs(x) < cm(403), np.abs(y) - MIDDLE_HALF, -9))
    front = z - front_height(x)
    slab = intersect(intersect(outline, front, 0.35), BACK - z, 0.55)
    # Rounded grips behind both ends.
    inner = (9.35 + 0.55 * np.maximum(BACK - z, 0) - np.abs(x)) * 0.87
    grip = intersect(intersect(outline, HUMP_BACK - z, 1.5), np.maximum(inner, z), 0.5)
    solid = np.minimum(slab, grip)

    dpad_x, dpad_y = px(*DPAD)
    panel = np.maximum(region(x, y, PANEL), front - PANEL_RISE)
    panel = np.maximum(panel, DPAD_RING + 0.03 - np.hypot(x - dpad_x, y - dpad_y))
    notch = region(x, y, POWER_NOTCH, 0.2)
    # The bezel is flat, so it stands out most at its sides.
    bezel = np.maximum(region(x, y, BEZEL), z - front_height(0) - BEZEL_RISE)
    bezel = subtract(bezel, np.maximum(notch, front_height(x) + PANEL_RISE - z), 0.04)
    return np.minimum(solid, np.maximum(np.minimum(panel, bezel), 0.8 - z))


def build_shell():
    low, high = (-13.9, -5.75, -3.2), (13.9, 5.75, 1.95)

    def face(x, y, z):
        return intersect(shell(x, y, z), SEAM_Z + SEAM / 2 - z, 0.03)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - SEAM_Z + SEAM / 2, 0.03)

    plate = finish(mesh_field(face, low, high, 0.06, 17_000), "body", GRAY)
    finish(mesh_field(back, low, high, 0.09, 9_000), "body_back", GRAY)
    return plate


def build_screen():
    top = front_height(0) + BEZEL_RISE
    for name, (left, high, right, low), lift, spec in (
        ("screen_glass", (707, 147, 1277, 633), 0.02, GLASS), ("screen", (742, 234, 1244, 554), 0.028, LCD),
    ):
        x, y = px((left + right) / 2, (high + low) / 2)
        size = (cm(right - left), cm(low - high), 0.06)
        finish(box(x, y, top + lift - 0.03, size, 0.008), name, spec)


def build_dpad():
    x, y = px(*DPAD)
    face = float(front_height(np.array(x))) + 0.16
    ring = [(DPAD_RING, -0.4), (DPAD_RING, -0.03), (DPAD_RING - 0.03, 0.0), (1.53, 0.0), (1.5, -0.06), (0.02, -0.06)]
    finish(lathe(ring, x, y, face, 72), "dpad_ring", RUBBER)
    dish = [(1.46, -0.1), (1.46, 0.02), (1.42, 0.05), (1.0, 0.02), (0.02, 0.02)]
    finish(lathe(dish, x, y, face, 64), "dpad_disc", GLOSS_BLACK)
    build_cross(x, y, face + 0.02, 1.24, 0.38, GLOSS_BLACK, rise=0.34)
    for sx in (-1, 1):
        for sy in (-1, 1):
            dot = box(x + sx * 0.82, y + sy * 0.86, face + 0.06, (0.15, 0.15, 0.08), 0.02)
            finish(dot, "dpad_dot", GLOSS_BLACK)


def build_buttons(plate):
    for name, center in FIRE_BUTTONS.items():
        x, y = px(*center)
        z = surface_z([plate], x, y)
        finish(button(x, y, z, 0.77, 0.3), name, GLOSS_BLACK)
    for name, center in CAPSULES.items():
        x, y = px(*center)
        z = float(front_height(np.array(x))) + PANEL_RISE
        finish(box(x, y, z + 0.08, (cm(76), cm(28), 0.4), 0.17, segments=5), name, RUBBER)


def build_face_printing():
    def surface(x):
        rise = PANEL_RISE if PANEL[0] < x * PIXELS_PER_CM + ORIGIN[0] < PANEL[2] else 0
        return float(front_height(np.array(x))) + rise + 0.008

    for text, center, size, turned in FACE_TEXT:
        x, y = px(*center)
        name = "label_" + text.lower().replace(" ", "_")
        printed(text, x, y, surface(x), size, name, ORANGE,
                roll=math.pi if turned else 0.0, lean=math.copysign(math.atan(END_SLOPE), x), stretch=0.85)
    pieces = []
    for points in FACE_LINES:
        for (ax, ay), (bx, by) in zip(points, points[1:]):
            x, y = px((ax + bx) / 2, (ay + by) / 2)
            size = (cm(abs(bx - ax)) + 0.035, cm(abs(by - ay)) + 0.035, 0.024)
            pieces.append(box(x, y, surface(x), size, 0.002, segments=1))
    finish(join(pieces), "label_lines", WHITE)


def build_speaker(plate):
    """Grid of holes with its outer corners cut away."""
    pitch, columns, rows = 20.5, 13, 16
    holes = []
    for column in range(columns):
        inset = max(column - 9, 0)
        margin = (0, 0, 1, 3)[inset] if inset else 0
        for row in range(margin, rows - margin):
            x, y = px(1571 + pitch * column, 244 + pitch * row)
            holes.append(lathe([(0.055, -0.01), (0.055, 0.008)], x, y, surface_z([plate], x, y), 6))
    finish(join(holes), "speaker", SCREW)


def build_edges_and_back():
    up = Vector((0, 1, 0))
    for name, x, radius in (("jack_power", 0.7, 0.26), ("jack_link", -1.35, 0.24), ("jack_phones", -3.85, 0.28)):
        finish(disc(x, MIDDLE_HALF, 0.35, radius, 0.06, 0.015, up, 24), name, METAL)
        finish(disc(x, MIDDLE_HALF + 0.02, 0.35, radius * 0.6, 0.06, 0.005, up, 20), f"{name}_hole", SCREW)
    for name, side in (("wheel_volume", 1), ("wheel_brightness", -1)):
        finish(disc(-6.05, side * (MIDDLE_HALF - 0.42), 0.0, 0.62, 0.4, 0.05, segments=20), name, RUBBER)
    finish(box(-2.55, 0, BACK, (6.0, 8.6, 0.06), 0.025), "battery_door", GRAY)
    finish(box(5.0, 0.3, BACK, (6.8, 5.6, 0.04), 0.01), "label_plate", LABEL_PLATE)
    finish(box(-7.4, 0.3, BACK, (3.2, 6.4, 0.04), 0.01), "label_plate", LABEL_PLATE)
    for corner in ((642, 95), (1343, 99), (640, 686), (1341, 689)):
        x, y = px(*corner)
        z = float(front_height(np.array(x))) + PANEL_RISE
        finish(disc(x, y, z, 0.12, 0.03, 0.005, segments=16), "screw_hole", SCREW)


def main():
    start_empty_scene()
    plate = build_shell()
    build_screen()
    build_dpad()
    build_buttons(plate)
    build_face_printing()
    build_speaker(plate)
    build_edges_and_back()
    export(output_path(), root="pad")


main()
