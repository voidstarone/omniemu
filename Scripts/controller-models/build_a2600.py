"""Builds the Atari 2600 CX40 joystick and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python-exit-code 1 \
        --python Scripts/controller-models/build_a2600.py \
        -- Sources/OmniEmu/Resources/pad_a2600.usdz

Plan sizes are measured on a photo taken from straight above, at 141 pixels
per centimetre for the 9.2 cm base; heights come from a three-quarter photo.
Object names are the contract with the app. Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import (  # noqa: E402
    BLACK, GLOSS_BLACK, ROUNDED_FONT, RUBBER, SCREW, cable_stub, loft, printed,
    rounded_rect,
)
from modelkit import disc, export, finish, output_path, start_empty_scene  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402

RED = ("fire_red", (0.82, 0.045, 0.02), 0.3)
ORANGE = ("marking_orange", (0.88, 0.27, 0.02), 0.45)

HALF, CORNER = 4.6, 0.95
FACE, FLOOR = 1.6, -1.7
SEAM, STEP = 1.02, -0.45
RING_OUTER, RING_INNER, MARK_RADIUS = 3.52, 2.78, 3.15
RECESS = 0.14
PLATE = 0.07
# The ring and stick sit off centre, away from the button.
STICK = (0.34, -0.34)
BUTTON = (-2.98, 2.98)
PAD_RADIUS = 1.2
# Degrees between marks; an arrow is the pair of pieces either side of it.
MARK_PITCH = 10


def lid(x, y, z):
    solid = intersect(rounded_rect(x, y, HALF, HALF, CORNER), z - FACE, 0.0)
    # Flat chamfer around the top, as on the real lid.
    solid = intersect(solid, (rounded_rect(x, y, HALF, HALF, CORNER) + z - FACE + 0.3) * 0.7071, 0.06)
    solid = intersect(solid, SEAM - z, 0.05)
    well = np.maximum(np.hypot(x - STICK[0], y - STICK[1]) - RING_INNER - 0.05, FACE - RECESS - z)
    return subtract(solid, well, 0.02)


def tub(x, y, z):
    """Lower half: straight upper band, then a step in and a slight taper."""
    inset = np.where(z > STEP, 0.05, 0.14 + 0.09 * (STEP - z))
    sides = rounded_rect(x, y, HALF, HALF, CORNER) + inset
    return intersect(intersect(sides, z - SEAM + 0.06, 0.03), FLOOR - z, 0.3)


def plate_edge(angles):
    """Distance from the stick to the edge of the glossy ring, which runs out
    to surround the fire button."""
    reach = np.array(BUTTON) - STICK
    low, high = np.zeros_like(angles), np.full_like(angles, 8.0)
    for _ in range(30):
        radius = (low + high) / 2
        u, v = radius * np.cos(angles), radius * np.sin(angles)
        along = np.clip((u * reach[0] + v * reach[1]) / (reach @ reach), 0, 1)
        pad = np.hypot(u - along * reach[0], v - along * reach[1]) - PAD_RADIUS
        ring = radius - RING_OUTER
        # Fillets where the pad joins the ring.
        blend = np.clip(0.5 + (pad - ring) / 0.6, 0, 1)
        inside = pad + (ring - pad) * blend - 0.3 * blend * (1 - blend) < 0
        low, high = np.where(inside, radius, low), np.where(inside, high, radius)
    return low


def build_plate():
    angles = np.linspace(0, 2 * np.pi, 240, endpoint=False)
    outer, inner = plate_edge(angles), np.full_like(angles, RING_INNER)
    rings = (
        (outer, -RECESS - 0.03), (outer, PLATE - 0.03), (outer - 0.04, PLATE),
        (inner + 0.03, PLATE), (inner, PLATE - 0.03), (inner, -RECESS - 0.03),
    )
    sections = [(list(zip(r * np.cos(angles), r * np.sin(angles))), height) for r, height in rings]
    finish(loft(sections, *STICK, FACE), "ring_plate", GLOSS_BLACK)


def build_marks():
    top = FACE + PLATE
    half_long, half_wide = 0.19, 0.1
    dash = [(-half_long, -half_wide), (half_long, -half_wide), (half_long, half_wide), (-half_long, half_wide)]
    # Half an arrowhead: a dash whose inner end kicks outward.
    hook = [(-0.24, -0.12), (0.2, -0.12), (0.2, 0.08), (0.0, 0.1), (-0.2, 0.3)]
    for step in range(36):
        angle = MARK_PITCH * (step + 0.5)
        from_arrow = (angle + 45) % 90 - 45
        is_arrow = abs(from_arrow) < MARK_PITCH
        if is_arrow and abs(angle - 90) < MARK_PITCH:
            continue  # TOP is printed here instead
        shape = dash
        if is_arrow:
            mirror = -1 if from_arrow > 0 else 1
            shape = [(u * mirror, v) for u, v in hook]
            shape = shape if mirror > 0 else shape[::-1]
        turn = math.radians(angle)
        x, y = STICK[0] + MARK_RADIUS * math.cos(turn), STICK[1] + MARK_RADIUS * math.sin(turn)
        piece = loft([(shape, -0.02), (shape, 0.015)], x, y, top, roll=turn - math.pi / 2)
        finish(piece, f"mark_{step}", ORANGE)
    printed("TOP", STICK[0], STICK[1] + MARK_RADIUS, top, 0.36, "mark_top", ORANGE, font=ROUNDED_FONT, stretch=1.15)


def hexagon(radius, corner=0.1):
    """Hexagon with softened corners and a flat toward the lower left
    corner of the base."""
    points = []
    for side in range(6):
        middle = math.radians(60 * side + 15)
        for turn in (-corner, 0, corner):
            shrink = 1 - 0.35 * corner if turn else 1 - 0.18 * corner
            points.append((radius * shrink * math.cos(middle + turn), radius * shrink * math.sin(middle + turn)))
    return points


def build_stick():
    floor = FACE - RECESS
    boot = [(2.6, -0.05), (2.6, 0.08), (2.44, 0.12)]
    for ridge, base in ((2.3, 0.16), (1.94, 0.42), (1.56, 0.66)):
        # Each rolled ridge drops into a groove before the next one.
        boot += [(ridge + 0.16 * math.cos(a), base + 0.16 * math.sin(a)) for a in np.radians((-20, 20, 60, 95, 135))]
        boot += [(ridge - 0.17, base + 0.03)]
    boot += [(1.2, 0.72), (0.02, 0.72)]
    finish(lathe(boot, *STICK, floor, 64), "boot", RUBBER)

    sections = [([(1.18 * math.cos(math.atan2(v, u)), 1.18 * math.sin(math.atan2(v, u))) for u, v in hexagon(1)], h)
                for h in (0.6, 0.86)]
    sections += [(hexagon(radius), h) for radius, h in (
        (1.12, 0.96), (1.0, 1.03), (0.98, 1.2), (0.86, 8.05), (0.84, 8.14), (0.78, 8.2),
    )]
    finish(loft(sections, *STICK, floor), "stick", RUBBER)


def build_button():
    collar = [(0.93, -0.1), (0.93, 0.01), (0.89, 0.02), (0.02, 0.02)]
    finish(lathe(collar, *BUTTON, FACE + PLATE), "button_gap", SCREW)
    dish = [
        (0.8, -0.1), (0.82, 0.28), (0.8, 0.35), (0.75, 0.38), (0.69, 0.37),
        (0.5, 0.31), (0.25, 0.28), (0.02, 0.275),
    ]
    finish(lathe(dish, *BUTTON, FACE + PLATE), "button_fire", RED)


def main():
    start_empty_scene()
    low, high = (-4.8, -4.8, 0.9), (4.8, 4.8, 1.8)
    finish(mesh_field(lid, low, high, 0.06, 9_000), "body", BLACK)
    finish(mesh_field(tub, (-4.8, -4.8, -1.9), (4.8, 4.8, 1.2), 0.07, 8_000), "body_back", BLACK)
    build_plate()
    build_marks()
    build_stick()
    build_button()
    for sx in (-1, 1):
        for sy in (-1, 1):
            finish(disc(sx * 3.3, sy * 3.3, FLOOR, 0.3, 0.04, 0.01, segments=24), "screw_hole", SCREW)
    cable_stub(2.2, HALF - 0.2, 0.2, 0.32, 1.1)
    export(output_path(), root="pad")


main()
