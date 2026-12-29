"""Builds OmniEmu's Xbox-layout gamepad model and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gamepad.py \
        -- Sources/OmniEmu/Resources/pad_xbox.usdz

The outline, control layout and trigger profile follow photos of Xbox One
and Series controllers; manufacturer logos are left off. Every rebindable
control is its own object, and its name is the contract with
`ControllerModelDescriptor.xboxPad`. Units are centimetres.
"""

import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import disc, export, finish, output_path, slab, start_empty_scene  # noqa: E402
from partskit import build_cross, build_stick, button, legend, surface_z  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smooth_curve, smoothstep, subtract,
)

SHELL = ("shell", (0.075, 0.08, 0.09), 0.55)
SHELL_BACK = ("shell_back", (0.03, 0.032, 0.036), 0.7)
GLOSS = ("gloss", (0.02, 0.021, 0.024), 0.16)
TRIGGER = ("trigger", (0.035, 0.037, 0.042), 0.4)
RUBBER = ("rubber", (0.03, 0.03, 0.033), 0.75)
METAL = ("metal", (0.5, 0.52, 0.55), 0.3)
LEGEND = ("legend", (0.75, 0.77, 0.8), 0.5)
LETTERS = {
    "A": ("legend_green", (0.28, 0.72, 0.08), 0.4),
    "B": ("legend_red", (0.85, 0.09, 0.05), 0.4),
    "X": ("legend_blue", (0.05, 0.36, 0.85), 0.4),
    "Y": ("legend_yellow", (0.95, 0.68, 0.03), 0.4),
}

LEFT_STICK, RIGHT_STICK = (-4.15, 1.6), (2.05, -0.8)
DPAD, FACE_BUTTONS = (-2.05, -0.8), (4.15, 1.6)
WELL_RADIUS = 1.12
DISH_RADIUS = 1.32
SEAM = 0.045

HALF_OUTLINE = [
    (1.7, 3.55), (2.25, 3.75), (2.9, 4.05), (3.7, 4.12), (4.6, 3.92), (5.4, 3.4), (5.95, 2.6),
    (6.35, 1.5), (6.75, 0.2), (7.12, -1.2), (7.45, -2.6), (7.6, -3.8), (7.42, -4.8), (6.85, -5.42),
    (6.15, -5.45), (5.55, -4.9), (4.95, -4.05), (4.3, -3.25), (3.6, -2.75), (2.7, -2.6), (1.3, -2.6),
]
OUTLINE = smooth_curve(
    [(0, 3.52)] + HALF_OUTLINE + [(0, -2.6)] + [(-x, y) for x, y in reversed(HALF_OUTLINE)]
)

# Trigger seen from the side as (z, y): a lever with a hollowed finger
# surface that flares up again at its tip.
TRIGGER_PROFILE = smooth_curve([
    (-0.7, 3.75), (-1.3, 3.98), (-1.9, 3.92), (-2.5, 3.66), (-3.05, 3.42), (-3.5, 3.38), (-3.78, 3.2),
    (-3.7, 2.9), (-3.2, 2.45), (-2.5, 1.9), (-1.6, 1.5), (-0.7, 1.5),
])


def grip_drop(y):
    """0 on the face, growing to 1 at the tips of the grips."""
    return np.clip((-y + 0.2) / 5.6, 0, 1) ** 1.5


def front_height(x, y):
    height = 1.3 - 1.75 * grip_drop(y) - 0.012 * x * x
    for cx, cy in (LEFT_STICK, RIGHT_STICK):
        # Collar rising toward the rim of the stick well.
        height = height + 0.26 * (1 - smoothstep(WELL_RADIUS, 1.95, np.hypot(x - cx, y - cy)))
    return height


def back_height(x, y):
    """Flat battery bay between two handles that swell toward the player's
    palms."""
    axis = 4.75 + (2.2 - y) * 0.2
    handle = np.exp(-(((np.abs(x) - axis) / 1.5) ** 2))
    swell = 1.35 * (1 - smoothstep(0.8, 3.4, y))
    return -1.45 - handle * swell - 0.25 * grip_drop(y)


def parting_height(x, y):
    """Seam between the face plate and the back shell."""
    return 0.15 - 1.75 * grip_drop(y) - 0.012 * x * x


def body(x, y, z):
    outline = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]
    front = intersect(outline, z - front_height(x, y), 0.95)
    return intersect(front, back_height(x, y) - z, 1.15)


def bumper_region(x, y, z):
    """The band the bumpers take from the top edge of the shell."""
    outline = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]
    band = -(outline + 0.8)
    region = intersect(band, 1.72 - np.abs(x), 0.1)
    region = intersect(region, 2.35 - y, 0.1)
    return intersect(region, -0.85 - z, 0.1)


def guide_panel(x, y, z):
    """The glossy panel between the bumpers, narrowing toward the face."""
    side = (np.abs(x) - 1.68 + 0.45 * np.maximum(3.3 - y, 0)) * 0.9
    return intersect(intersect(side, 2.25 - y, 0.15), -0.85 - z, 0.1)


def trigger(x, y, z):
    """Lever that narrows toward its top and is well rounded all over, so it
    reads as a cone from behind."""
    across = np.abs(x) - 4.4
    lean = y + 0.3 * across
    profile = polygon_distance(TRIGGER_PROFILE, *np.broadcast_arrays(z, lean))
    # The inner side leans outward going up; the outer side follows the body.
    rise = np.clip(lean - 1.6, 0, 2.6)
    inner, outer = 1.2 - 0.3 * rise, 1.12 - 0.1 * rise
    sides = np.maximum(-across - inner, across - outer)
    return intersect(profile, sides, 0.55)


def wells(x, y, z):
    cuts = [np.hypot(x - cx, y - cy) - WELL_RADIUS for cx, cy in (LEFT_STICK, RIGHT_STICK)]
    stick = np.maximum(np.minimum(*cuts), 0.35 - z)
    # The d-pad sits in a shallow bowl.
    radius = 3.6
    top = 1.3 - 0.012 * DPAD[0] ** 2 - 1.75 * float(grip_drop(np.array(DPAD[1])))
    depth = 0.3
    dx, dy = x - DPAD[0], y - DPAD[1]
    center = top - depth + radius
    bowl = np.sqrt(dx**2 + dy**2 + (z - center) ** 2) - radius
    bowl = np.maximum(bowl, np.hypot(dx, dy) - DISH_RADIUS)
    return np.minimum(stick, bowl)


def shell(x, y, z):
    solid = subtract(body(x, y, z), wells(x, y, z), 0.06)
    for part in (bumper_region, guide_panel):
        solid = subtract(solid, part(x, y, z) - SEAM, 0.04)
    return subtract(solid, trigger(x, y, z) - 0.07, 0.05)


def build_shell():
    low, high = (-8, -5.9, -3.4), (8, 4.6, 1.9)

    def face(x, y, z):
        return intersect(shell(x, y, z), parting_height(x, y) + SEAM / 2 - z, 0.04)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - parting_height(x, y) + SEAM / 2, 0.04)

    plate = finish(mesh_field(face, low, high, 0.06, 32_000), "body", SHELL)
    finish(mesh_field(back, low, high, 0.075, 16_000), "body_back", SHELL_BACK)
    return plate


def build_top_edge():
    for side, suffix in ((-1, "left"), (1, "right")):
        low = (min(side * 1.5, side * 6.8), 1.9, -1.1)
        high = (max(side * 1.5, side * 6.8), 4.5, 1.6)

        def bumper(x, y, z):
            part = intersect(body(x, y, z) - 0.03, bumper_region(x, y, z), 0.09)
            return subtract(part, trigger(x, y, z) - 0.07, 0.03)

        finish(mesh_field(bumper, low, high, 0.045, 9_000), f"shoulder_{suffix}", GLOSS)
        low = (min(side * 2.9, side * 5.8), 1.2, -4.0)
        high = (max(side * 2.9, side * 5.8), 4.8, -0.5)
        finish(mesh_field(trigger, low, high, 0.06, 7_000), f"trigger_{suffix}", TRIGGER)

    def panel(x, y, z):
        return intersect(body(x, y, z), guide_panel(x, y, z), 0.05)

    finish(mesh_field(panel, (-2, 2, -1.1), (2, 4, 1.6), 0.045, 6_000), "guide_panel", GLOSS)


def build_face_buttons(plate):
    cx, cy = FACE_BUTTONS
    spread = 1.05
    for name, letter, dx, dy in (
        ("button_south", "A", 0, -1), ("button_east", "B", 1, 0),
        ("button_west", "X", -1, 0), ("button_north", "Y", 0, 1),
    ):
        x, y = cx + dx * spread, cy + dy * spread
        z = surface_z([plate], x, y)
        cap = finish(button(x, y, z, 0.53, 0.24), name, GLOSS)
        legend(letter, x, y, z + 0.235, 0.68, cap, LETTERS[letter])


def build_sticks():
    for name, (x, y) in (("stick_left", LEFT_STICK), ("stick_right", RIGHT_STICK)):
        build_stick(name, x, y, float(front_height(np.array(x), np.array(y))), GLOSS, RUBBER)


def build_dpad(plate):
    cx, cy = DPAD
    build_cross(cx, cy, surface_z([plate], cx, cy), 1.1, 0.37, GLOSS)


def build_center(plate):
    for name, x in (("button_select", -0.95), ("button_start", 0.95)):
        y = 1.45
        z = surface_z([plate], x, y)
        cap = finish(button(x, y, z, 0.33, 0.12), name, GLOSS)
        if name == "button_start":
            for row in (-1, 0, 1):
                bar = slab(x, y + row * 0.11, z + 0.12, (0.28, 0.04, 0.03), 0.005)
                finish(bar, f"legend_{name}_{row + 1}", LEGEND, cap)
        else:
            # Two overlapping window outlines.
            for index, (sx, sy) in enumerate(((-0.06, 0.05), (0.06, -0.05))):
                lift = z + 0.12 + index * 0.012
                frame = slab(x + sx, y + sy, lift, (0.21, 0.16, 0.03), 0.005)
                finish(frame, f"legend_{name}_{index}", LEGEND, cap)
                hole = slab(x + sx, y + sy, lift + 0.008, (0.14, 0.09, 0.03), 0.005)
                finish(hole, f"legend_{name}_{index}_inner", GLOSS, cap)
    panel = bpy.data.objects["guide_panel"]
    finish(disc(0, 2.85, surface_z([panel], 0, 2.85), 0.52, 0.12, 0.05), "guide", METAL)


def build_back_details():
    bay = slab(0, 0.95, -1.47, (4.9, 3.7, 0.1), 0.045)
    finish(bay, "battery_door", SHELL_BACK)


def main():
    start_empty_scene()
    plate = build_shell()
    build_top_edge()
    build_face_buttons(plate)
    build_sticks()
    build_dpad(plate)
    build_center(plate)
    build_back_details()
    export(output_path(), root="pad")


main()
