"""Builds the Atari 7800 ProLine joystick (CX24) and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_a7800.py \
        -- Sources/OmniEmu/Resources/pad_a7800.usdz

Corner positions were solved from two photos taken at different angles, using
the joystick's mirror symmetry. Object names are the contract with the app.
Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import (  # noqa: E402
    ALUMINUM, BLACK, GLOSS_BLACK, RUBBER, SCREW, box, cable_stub, line, loft, mesh_sloped,
    rainbow,
)
from modelkit import disc, export, finish, join, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smoothstep, subtract  # noqa: E402

ORANGE = ("fire_orange", (0.85, 0.12, 0.012), 0.4)
SHAFT = ("shaft", (0.3, 0.31, 0.33), 0.35)

FRONT, BACK = -8.05, 8.3
PLATE_HALF = 1.75
PLATE_FRONT, PLATE_BACK = (-7.77, 0.85), (0.07, 1.12)
RIBS_FRONT, RIBS_BACK = (4.22, 1.1), (8.2, 0.52)
PLATE_TILT = math.atan2(PLATE_BACK[1] - PLATE_FRONT[1], PLATE_BACK[0] - PLATE_FRONT[0])
RIBS_TILT = math.atan2(RIBS_BACK[1] - RIBS_FRONT[1], RIBS_BACK[0] - RIBS_FRONT[0])
SEAM = 0.08
SEAM_FRONT, SEAM_SLOPE = 0.2, -0.0387
STICK_Y = 2.05
# Size of the front chamfer the metal plate is bent over.
LIP = 0.3
COLLAR_FRONT, COLLAR_CREST, COLLAR_BACK = 0.12, 1.0, 3.4

# Fire button seen from the side, as (y, z).
BUTTON_PROFILE = np.array([
    (4.3, 1.2), (6.75, 0.88), (7.4, -0.05), (7.3, -0.8), (5.6, -1.72), (4.5, -1.76),
])


def top_height(y):
    height = line(y, PLATE_FRONT, PLATE_BACK)
    height = np.where(y > PLATE_BACK[0], line(y, PLATE_BACK, RIBS_FRONT), height)
    return np.where(y > RIBS_FRONT[0], line(y, RIBS_FRONT, RIBS_BACK), height)


def seam_height(y):
    return SEAM_FRONT + SEAM_SLOPE * (y - FRONT)


def bottom_height(y):
    return line(y, (FRONT, -0.3), (BACK, -2.1))


def half_width(y):
    """Half the width at the seam; the case widens toward the fire buttons."""
    return line(y, (FRONT, 2.05), (7.7, 3.4))


def hull(x, y, z):
    across = np.abs(x)
    top, seam, width = top_height(y), seam_height(y), half_width(y)
    # The flanks are steep at the front and open into flat shoulders in front
    # of the fire buttons.
    shoulder = 1.86 + 1.05 * smoothstep(-2.5, 3.9, y)
    flank = across - (shoulder + (width - shoulder) * np.clip((top - z) / (top - seam), 0, 1))
    belly = across - width + np.maximum(seam - z, 0) * 0.3
    sides = np.maximum(flank * 0.85, belly)
    ends = np.maximum(y - BACK, FRONT - y)
    ends = np.maximum(ends, ((across - 2.0) * 0.8 + (y - BACK) * 1.5) / 1.7)
    ends = np.maximum(ends, (FRONT - y + z - top + LIP) * 0.7071)
    ends = np.maximum(ends, (y - BACK + z - top + 0.3) * 0.7071)
    solid = intersect(intersect(sides, ends, 0.12), z - top, 0.05)
    return intersect(solid, (bottom_height(y) - z), 0.4)


def collar(x, y, z):
    """Raised block the stick comes out of, highest at its front lip."""
    height = np.minimum(
        line(y, (COLLAR_CREST, 1.72), (COLLAR_BACK, 1.22)),
        np.minimum(1.1 + (1.78 - np.abs(x)) * 0.85, 1.1 + (y - COLLAR_FRONT) * 0.7),
    )
    block = np.maximum((z - height) * 0.75, np.abs(x) - PLATE_HALF)
    return np.maximum(np.maximum(block, y - RIBS_FRONT[0]), 0.6 - z)


def funnel(x, y, z):
    rise = np.maximum(z - 0.5, 0)
    walls = np.maximum(np.abs(x) - 0.5 - 0.5 * rise, np.abs(y - 2.1) - 0.5 - 0.5 * rise)
    return np.maximum(walls * 0.9, 0.35 - z)


def button_outline(y, z):
    return polygon_distance(BUTTON_PROFILE, y[0], z[0])[None]


def shell(x, y, z):
    solid = np.minimum(hull(x, y, z), collar(x, y, z))
    solid = subtract(solid, funnel(x, y, z), 0.02)
    pocket = np.maximum(button_outline(y, z) - 0.07, 2.56 - np.abs(x))
    return subtract(solid, pocket, 0.02)


def build_shell():
    frame = (FRONT, SEAM_FRONT, SEAM_SLOPE)

    def upper(x, y, z):
        return intersect(shell(x, y, z), seam_height(y) + SEAM / 2 - z, 0.03)

    def lower(x, y, z):
        return intersect(shell(x, y, z), z - seam_height(y) + SEAM / 2, 0.03)

    finish(mesh_sloped(upper, *frame, (-3.6, -0.15, -0.1), (3.6, 16.6, 2.2), 0.05, 24_000), "body", BLACK)
    finish(mesh_sloped(lower, *frame, (-3.6, -0.15, -2.1), (3.6, 16.6, 0.1), 0.05, 9_000), "body_back", GLOSS_BLACK)


def build_ribs():
    count = 14
    pitch = (RIBS_BACK[0] - RIBS_FRONT[0]) / count
    ribs = []
    for index in range(count):
        y = RIBS_FRONT[0] + pitch * (index + 0.5)
        ribs.append(box(0, y, float(top_height(y)) + 0.03, (3.7, pitch * 0.62, 0.14), 0.045, RIBS_TILT))
    finish(join(ribs), "ribs", BLACK)
    # Small grip ridges on the front slope of the collar.
    ridges = [
        box(-0.6 + 0.15 * n, 0.55, 1.43, (0.05, 0.62, 0.08), 0.01, math.atan(0.7), segments=1) for n in range(9)
    ]
    finish(join(ridges), "ridges", GLOSS_BLACK)


def build_plate():
    middle = (PLATE_FRONT[0] + PLATE_BACK[0]) / 2
    length = PLATE_BACK[0] - PLATE_FRONT[0]
    plate = box(0, middle, float(top_height(middle)), (PLATE_HALF * 2, length, 0.1), 0.03, PLATE_TILT)
    finish(plate, "plate", ALUMINUM)
    y = FRONT + LIP / 2
    lip = box(0, y, float(top_height(y)) - LIP / 2, (PLATE_HALF * 2, LIP * 1.35, 0.08), 0.03, math.pi / 4)
    finish(lip, "plate_lip", ALUMINUM)
    rainbow("stripe", (0.6, -6.2), (0.6, -1.35), 0.2, lambda y: float(top_height(y)) + 0.045, PLATE_TILT)


def build_fire_buttons():
    def button(x, y, z):
        across = np.abs(x) - line(y, (4.3, 3.42), (7.4, 3.72))
        outline = button_outline(y, z)
        block = np.maximum(outline, across)
        block = intersect(block, (outline + across + 0.24) * 0.7071, 0.03)
        # Shallow thumb rest.
        rest = np.sqrt((np.abs(x) - 6.5) ** 2 + (y - 5.7) ** 2 + (z + 0.2) ** 2) - 3.12
        return np.maximum(subtract(block, rest, 0.03), 2.62 - np.abs(x))

    for low_x, high_x, suffix in ((-3.95, -2.3, "left"), (2.3, 3.95, "right")):
        cap = mesh_field(button, (low_x, 4.1, -2.0), (high_x, 7.6, 1.1), 0.04, 4_000)
        finish(cap, f"button_{suffix}", ORANGE)


def knob_outline(radius, rib):
    """Circle with six groups of three raised ribs."""
    points = []
    for degree in range(0, 360, 2):
        from_group = (degree + 30) % 60 - 30
        raised = min(abs(from_group - at) for at in (-10, 0, 10)) <= 2
        r = radius + (rib if raised else 0)
        points.append((r * math.cos(math.radians(degree)), r * math.sin(math.radians(degree))))
    return points


def build_stick():
    finish(lathe([(0.55, -0.1), (0.5, 0.0), (0.02, 0.0)], 0, STICK_Y, 0.42, 24), "stick_hole", SCREW)
    finish(lathe([(0.3, 0), (0.3, 1.4), (0.02, 1.4)], 0, STICK_Y, 0.4, 24), "stick_shaft", SHAFT)
    sections = [
        (knob_outline(radius, rib), height) for radius, rib, height in (
            (0.34, 0, 0.0), (0.36, 0.015, 0.05), (0.5, 0.015, 3.3), (0.55, 0, 3.38), (1.3, 0, 3.4),
            (1.42, 0, 3.46), (1.48, 0, 3.65), (1.46, 0.06, 3.7), (1.28, 0.06, 4.7), (1.25, 0, 4.76),
            (1.18, 0, 4.96), (1.05, 0, 5.1), (0.92, 0, 5.14), (0.9, 0, 5.1), (0.87, 0, 5.1),
            (0.85, 0, 5.13),
        )
    ]
    finish(loft(sections, 0, STICK_Y, 1.7), "stick", RUBBER)


def main():
    start_empty_scene()
    build_shell()
    build_ribs()
    build_plate()
    build_fire_buttons()
    build_stick()
    for x, y in ((-1.4, -6.8), (1.4, -6.8), (-2.0, 6.8), (2.0, 6.8)):
        finish(disc(x, y, float(bottom_height(y)), 0.22, 0.05, 0.01, segments=20), "screw_hole", SCREW)
    cable_stub(0, BACK - 0.2, -0.5, 0.42, 1.5)
    export(output_path(), root="pad")


main()
