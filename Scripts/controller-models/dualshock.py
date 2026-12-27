"""The PlayStation pad shape shared by the original, DualShock 2 and
DualShock 3 models: two round pods with grips, a bar between them, shoulder
tabs and, on the DualShocks, two stick collars.

Proportions come from cameras fitted to photos of each pad.
"""

import math
from dataclasses import dataclass

import numpy as np

from modelkit import finish, join, slab
from partskit import lathe, surface_z
from sdfkit import intersect, mesh_field, subtract
from sonykit import (
    DIRECTIONS, arrow, cross_outline, dpad_keys, face_buttons, flatten_shading, key, print_text, stroke, smooth_union,
)

FACE = 1.3
POD_RADIUS = 2.5
GRIP_TOP_RADIUS = 2.4
POD_Y = 1.2
SEAM = 0.05
BUTTON_SPREAD = 1.28
STICK_X, STICK_Y = 2.25, POD_Y - 2.36
COLLAR_RADIUS, WELL_RADIUS = 1.57, 1.2
TAB_TOP = POD_Y + 3.72
L1_Z, L2_Z = -0.12, -1.24
SHOULDER_RISE = 0.22
# How far the grips are flattened front to back.
GRIP_FLATTENING = 1.12


@dataclass(frozen=True)
class Shell:
    """What differs between the pads. `tip` is the centre of the rounded end
    of the right grip and `tip_radius` its radius."""

    spacing: float
    bar_top: float
    bar_bottom: float
    tip: tuple
    tip_radius: float
    sticks: bool


def pods(shell, x, y, z):
    draft = 0.05 * np.clip(FACE - z, 0, 2)
    drum = np.hypot(np.abs(x) - shell.spacing, y - POD_Y) - POD_RADIUS - draft
    drum = intersect(drum, z - FACE, 0.16)
    return intersect(drum, -1.55 - z, 0.8)


def grips(shell, x, y, z):
    start = np.array((shell.spacing, POD_Y - 0.2, -0.85))
    axis = np.array(shell.tip) - start
    offset = (np.abs(x) - start[0], y - start[1], z - start[2])
    along = np.clip(sum(o * a for o, a in zip(offset, axis)) / (axis @ axis), 0, 1)
    dx, dy, dz = (o - along * a for o, a in zip(offset, axis))
    radius = GRIP_TOP_RADIUS + (shell.tip_radius - GRIP_TOP_RADIUS) * along
    return np.sqrt(dx**2 + dy**2 + (dz * GRIP_FLATTENING) ** 2) - radius


def bar(shell, x, y, z):
    middle = (shell.bar_top + shell.bar_bottom) / 2
    half = (shell.bar_top - shell.bar_bottom) / 2
    box = intersect(np.abs(y - middle) - half, z - (FACE - 0.1), 0.2)
    # Below the pods the ends of the bar must stay hidden in the collars.
    reach = np.where(shell.sticks & (y < POD_Y - 1.2), STICK_X, shell.spacing)
    return intersect(np.maximum(box, np.abs(x) - reach), -1.15 - z, 0.35)


def collars(x, y, z):
    ring = np.hypot(np.abs(x) - STICK_X, y - STICK_Y) - COLLAR_RADIUS
    return intersect(intersect(ring, z - FACE, 0.14), -1.62 - z, 0.5)


def tabs(shell, x, y, z):
    """The blocks above the pods that carry the shoulder buttons. The outer
    side leans in more than the inner one."""
    across = np.abs(x) - shell.spacing
    rise = np.clip(y - POD_Y - 2.0, 0, 2)
    sides = np.maximum(across - (1.46 - 0.13 * rise), -across - (1.32 - 0.1 * rise))
    top = y - (TAB_TOP - 0.07 * np.maximum(across, 0) ** 2)
    front = (z - (1.0 - 0.14 * rise)) * 0.96
    block = intersect(intersect(sides, top, 0.22), front, 0.16)
    return np.maximum(intersect(block, -1.95 - z, 0.5), POD_Y - y)


def shell_field(shell):
    def field(x, y, z):
        solid = smooth_union(pods(shell, x, y, z), grips(shell, x, y, z), 0.16)
        solid = smooth_union(solid, tabs(shell, x, y, z), 0.14)
        solid = smooth_union(solid, bar(shell, x, y, z), 0.12)
        if shell.sticks:
            solid = smooth_union(solid, collars(x, y, z), 0.12)
            well = np.hypot(np.abs(x) - STICK_X, y - STICK_Y) - WELL_RADIUS
            solid = subtract(solid, np.maximum(well, 0.3 - z), 0.05)
        return solid

    return field


def parting_height(shell, y):
    """Seam between the two halves, sinking with the grips."""
    along = np.clip((POD_Y - 1.4 - y) / (POD_Y - 1.4 - shell.tip[1]), 0, 1.4)
    return -0.7 + (shell.tip[2] + 0.45) * along


def build_shell(shell, spec, triangles=(24_000, 9_000)):
    """Meshes both halves and returns the front one."""
    field = shell_field(shell)
    reach = shell.tip[0] + shell.tip_radius + 0.2
    low = (-reach, shell.tip[1] - shell.tip_radius - 0.2, shell.tip[2] - shell.tip_radius - 0.2)
    high = (reach, TAB_TOP + 0.2, FACE + 0.2)

    def front(x, y, z):
        return intersect(field(x, y, z), parting_height(shell, y) + SEAM / 2 - z, 0.05)

    def back(x, y, z):
        return intersect(field(x, y, z), z - parting_height(shell, y) + SEAM / 2, 0.05)

    plate = finish(mesh_field(front, low, high, 0.06, triangles[0]), "body", spec)
    rear = finish(mesh_field(back, low, high, 0.08, triangles[1]), "body_back", spec)
    for half in (plate, rear):
        flatten_shading(half)
    return plate


def build_pod_faces(shell, key_spec, button_spec, groove_spec, key_rise=0.34):
    """Direction keys, face buttons and the moulded crosses around them."""
    dpad_keys(-shell.spacing, POD_Y, FACE, 0.27, 1.3, 0.46, key_rise, key_spec)
    face_buttons(shell.spacing, POD_Y, FACE, BUTTON_SPREAD, 0.54, 0.24, button_spec, 0.27, 0.05)
    lines = [stroke(cross_outline(1.9, 0.68), 0.035, side * shell.spacing, POD_Y, FACE) for side in (-1, 1)]
    for dx, dy in DIRECTIONS.values():
        x, y = -shell.spacing + dx * 1.6, POD_Y + dy * 1.6
        lines.append(stroke(arrow(0.13, (dx, dy)), 0.03, x, y, FACE))
    finish(join(lines), "pod_grooves", groove_spec)


def build_select_start(plate, y, half_gap, spec, text_spec, label_offset):
    """The rectangular select key, the pointed start key and their names."""
    z = surface_z([plate], half_gap, y)
    rectangle = [(0.36, 0.22), (-0.36, 0.22), (-0.36, -0.22), (0.36, -0.22)]
    wedge = [(0.42, 0.05), (-0.34, 0.27), (-0.34, -0.27), (0.42, -0.05)]
    for name, x, outline in (("select", -half_gap, rectangle), ("start", half_gap, wedge)):
        key([(x + px, y + py) for px, py in outline], z, 0.2, f"button_{name}", spec, edge=0.05, triangles=700)
        print_text(name.upper(), f"label_{name}", x, y + label_offset, z, 0.38, text_spec)


def build_sticks(ball_spec, cap_spec):
    """Domed DualShock sticks standing in their collars."""
    ball = [(1.05 * math.cos(a), 0.6 * math.sin(a)) for a in (math.pi / 2 * s / 8 for s in range(8))]
    cap = [(0.4, -0.35), (0.4, 0.3), (0.62, 0.42), (0.92, 0.47), (1.02, 0.55), (1.05, 0.64), (1.02, 0.74)]
    cap += [(1.02 * math.cos(a), 0.74 + 0.27 * math.sin(a)) for a in (math.pi / 2 * s / 8 for s in range(1, 8))]
    cap += [(0.02, 1.01)]
    for name, x in (("stick_left", -STICK_X), ("stick_right", STICK_X)):
        finish(lathe([(1.05, -0.3)] + ball, x, STICK_Y, FACE - 0.62, 40), f"ball_{name}", ball_spec)
        finish(lathe(cap, x, STICK_Y, FACE + 0.12, 40), name, cap_spec)


def build_shoulders(shell, spec, text_spec, triggers=None):
    """L1 and R1, and L2 and R2 as matching keys unless `triggers` builds
    them. Numbers read from the cable side, as on the pads."""
    rows = [("shoulder", "1", L1_Z)] + ([] if triggers else [("trigger", "2", L2_Z)])
    for side, suffix in ((-1, "left"), (1, "right")):
        x = side * shell.spacing
        for prefix, digit, z in rows:
            name = f"{prefix}_{suffix}"
            cap = finish(slab(x, TAB_TOP + SHOULDER_RISE - 0.3, z, (2.12, 0.6, 0.86), 0.13), name, spec)
            print_text(digit, f"legend_{name}", x, TAB_TOP + SHOULDER_RISE, z, 0.36, text_spec, cap, (-1, 0, 0), (0, 0, 1))
        if triggers:
            triggers(side, suffix, x)
        letter = "L" if side < 0 else "R"
        print_text(
            letter, f"label_{suffix}", x, POD_Y + 3.1, 0.85, 0.4, text_spec, None, (1, 0, 0), (0, 1, -0.14),
        )
