"""Builds the Sega Game Gear handheld as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gamegear.py \
        -- Sources/OmniEmu/Resources/pad_gamegear.usdz

Positions were solved from three photos at once, with the middle of the
screen as the origin and the real 21 cm width as scale. Logos are left off.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, at, disc, export, finish, join, output_path, slab, start_empty_scene,
)
from partskit import lathe, surface_z  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smoothstep, subtract  # noqa: E402
from sonykit import DIRECTIONS, dots, flatten_shading, key, open_curve, print_text, stroke  # noqa: E402

SHELL = ("shell", (0.036, 0.037, 0.041), 0.45)
FRAME = ("frame", (0.03, 0.031, 0.036), 0.25)
LENS = ("lens", (0.003, 0.003, 0.003), 0.12)
BEZEL = ("bezel", (0.12, 0.122, 0.13), 0.4)
SCREEN = ("screen", (0.05, 0.052, 0.052), 0.2)
KEY = ("key", (0.008, 0.008, 0.009), 0.12)
BLUE = ("start", (0.035, 0.1, 0.62), 0.3)
RED = ("power_switch", (0.75, 0.06, 0.02), 0.45)
PRINT = ("print", (0.68, 0.68, 0.6), 0.5)
RECESS = ("recess", (0.002, 0.002, 0.002), 0.6)
LAMP = ("lamp", (0.07, 0.06, 0.06), 0.3)
METAL = ("metal", (0.45, 0.44, 0.42), 0.35)

FRONT, BACK, PARTING = 1.85, -1.68, -0.15
SEAM = 0.05
DPAD, DPAD_RADIUS = (-8.13, -0.2), 1.24
BUTTONS = {"button_1": (7.04, -1.01), "button_2": (8.58, 0.18)}
BUTTON_RADIUS = 0.57


def mirrored(right_half):
    return np.array(right_half + [(-x, y) for x, y in reversed(right_half) if x > 0])


OUTLINE = mirrored(open_curve([
    (0, 3.98), (4, 3.93), (7.5, 3.8), (9.2, 3.66), (9.75, 3.3), (10.02, 2.2), (10.3, 0), (10.42, -2),
    (10.35, -4), (10.05, -5.5), (9.3, -6.4), (8.0, -6.72), (5, -6.95), (0, -7.1),
], 5))
# The glossier piece around the screen, running out over the top edge.
FRAME_OUTLINE = mirrored(open_curve([
    (7.62, 4.6), (7.5, 3.8), (6.78, 0.87), (5.95, -1.2), (5.05, -3.05), (4.1, -4.2), (2.95, -4.62), (0, -4.7),
], 5))
LENS_OUTLINE = mirrored(open_curve([
    (0, 3.64), (3, 3.52), (5.5, 3.3), (6.25, 2.95), (6.5, 2.25), (6.2, 0.7), (5.55, -1.1), (4.65, -2.75),
    (3.75, -3.55), (2.75, -3.8), (0, -3.9),
], 5))


def flat_distance(polygon, x, y):
    return polygon_distance(polygon, x[..., 0], y[..., 0])[..., None]


def front_height(x, y):
    """Flat around the screen, rolling off to the bottom edge, with a thumb
    hollow by the direction pad and another under the buttons."""
    height = FRONT - 0.5 * np.clip((-4.6 - y) / 2.5, 0, 1) ** 2
    edge = 1 - smoothstep(8.4, 10.0, np.abs(x))
    left = np.hypot(x + 9.0, y + 0.95)
    fade = 1 - smoothstep(-0.6, 2.2, y)
    height = height - 0.34 * (1 - smoothstep(1.95, 2.8, left)) * fade * edge
    along = (x - 8.5) * 0.72 + (y + 1.1) * 0.69
    across = (x - 8.5) * -0.69 + (y + 1.1) * 0.72
    right = np.hypot(along / 3.2, np.where(across > 0, across / 1.3, across / 1.35))
    return height - 0.36 * (1 - smoothstep(0.55, 1.0, right)) * edge


def back_height(x, y):
    """The battery bays stand proud on both sides."""
    return BACK + 0.28 * (1 - smoothstep(3.7, 5.2, np.abs(x)))


def body(x, y, z):
    outline = flat_distance(OUTLINE, x, y)
    solid = intersect(outline, z - front_height(x, y), 0.7)
    return intersect(solid, back_height(x, y) - z, 0.7)


def region(x, y, z):
    return np.maximum(flat_distance(FRAME_OUTLINE, x, y), PARTING - z)


def shell(x, y, z):
    solid = subtract(body(x, y, z), region(x, y, z) - SEAM, 0.05)
    wells = np.hypot(x - DPAD[0], y - DPAD[1]) - DPAD_RADIUS - 0.09
    for bx, by in BUTTONS.values():
        wells = np.minimum(wells, np.hypot(x - bx, y - by) - BUTTON_RADIUS - 0.07)
    return subtract(solid, np.maximum(wells, FRONT - 0.75 - z), 0.06)


def build_body():
    low, high = (-10.7, -7.4, -2.2), (10.7, 4.3, 2.1)

    def face(x, y, z):
        return intersect(shell(x, y, z), PARTING + SEAM / 2 - z, 0.05)

    def rear(x, y, z):
        slot = np.maximum(np.maximum(np.abs(x) - 3.05, 1.3 - y), z + 0.75)
        return intersect(subtract(body(x, y, z), slot, 0.06), z - PARTING + SEAM / 2, 0.05)

    def frame(x, y, z):
        return intersect(body(x, y, z), region(x, y, z), 0.05)

    front = finish(mesh_field(face, low, high, 0.07, 19_000), "body", SHELL)
    parts = [front, finish(mesh_field(rear, low, high, 0.09, 7_000), "body_back", SHELL)]
    parts.append(finish(mesh_field(frame, (-7.9, -4.9, -0.5), (7.9, 4.3, 2.1), 0.07, 7_000), "frame", FRAME))
    for part in parts:
        flatten_shading(part)
    return front


def screen_bezel(z):
    """Picture frame sloping down from its rim to the glass."""
    rings = [((3.92, 3.07), -0.02), ((3.9, 3.05), 0.13), ((3.78, 2.93), 0.15), ((3.33, 2.55), 0.02)]
    vertices = [(sx * w, sy * h, lift) for (w, h), lift in rings for sx, sy in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
    faces = [
        (ring * 4 + s, ring * 4 + (s + 1) % 4, ring * 4 + 4 + (s + 1) % 4, ring * 4 + 4 + s)
        for ring in range(3) for s in range(4)
    ]
    mesh = bpy.data.meshes.new("bezel")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("bezel", mesh)
    bpy.context.collection.objects.link(obj)
    obj.matrix_world = Matrix.Translation(at(0, 0, z)) @ MODEL_TO_BLENDER
    return obj


def build_screen():
    flatten_shading(key(LENS_OUTLINE, FRONT, 0.04, "lens", LENS, edge=0.03, triangles=2_500))
    top = FRONT + 0.04
    finish(screen_bezel(top), "bezel", BEZEL)
    finish(slab(0, 0, top, (6.66, 5.1, 0.03), 0.005), "screen", SCREEN)
    finish(disc(-4.84, 0.81, top, 0.13, 0.03, 0.01, segments=20), "lamp", LAMP)
    print_text("POWER", "label_power", -4.86, 0.36, top, 0.22, PRINT)


def build_dpad():
    """Round pad with a raised cross, split along its diagonals."""
    cx, cy = DPAD
    base = FRONT - 0.42

    def pad(x, y, z):
        dx, dy = np.abs(x - cx), np.abs(y - cy)
        distance = np.hypot(dx, dy)
        corner = smoothstep(0.42, 0.5, np.minimum(dx, dy))
        top = base + 0.5 + 0.08 * (distance / DPAD_RADIUS) ** 2 - 0.1 * corner
        return intersect(intersect(distance - DPAD_RADIUS, z - top, 0.1), base - 0.4 - z)

    for name, (tx, ty) in DIRECTIONS.items():
        def quarter(x, y, z, tx=tx, ty=ty):
            forward = (x - cx) * tx + (y - cy) * ty
            sideways = np.abs((x - cx) * ty - (y - cy) * tx)
            return intersect(pad(x, y, z), (sideways - forward) * 0.7071 + 0.014, 0.02)

        low, high = (cx - 1.4, cy - 1.4, base - 0.5), (cx + 1.4, cy + 1.4, base + 0.75)
        cap = finish(mesh_field(quarter, low, high, 0.035, 2_200), f"dpad_{name}", KEY)
        mark = [(tx * r, ty * r) for r in (0.86, 1.02)]
        finish(
            stroke(mark, 0.03, cx, cy, base + 0.56, closed=False), f"legend_dpad_{name}", LAMP, cap,
        )


def build_buttons(plate):
    for name, (x, y) in BUTTONS.items():
        dome = [
            (BUTTON_RADIUS * math.cos(a) ** 0.6, 0.3 + 0.17 * math.sin(a))
            for a in (math.pi / 2 * s / 9 for s in range(9))
        ]
        finish(lathe([(BUTTON_RADIUS, -0.5)] + dome + [(0.02, 0.47)], x, y, FRONT - 0.27), name, KEY)
    lean = Vector((0.53, 1.17)).normalized()
    outward = Vector((lean.y, -lean.x))
    middle = Vector((7.07, 1.78))
    half_moon = [
        middle + lean * 0.64 * math.cos(a) + outward * 0.62 * math.sin(a)
        for a in (math.pi * s / 18 for s in range(19))
    ]
    z = surface_z([plate], 7.6, 1.6)
    key([tuple(p) for p in half_moon], z, 0.2, "button_start", BLUE, edge=0.1)

    print_text("START", "label_start", 8.25, 1.87, surface_z([plate], 8.25, 1.87), 0.4, PRINT)
    tilt = {"right": (0.77, 0.64, 0), "up": (-0.64, 0.77, 0)}
    for digit, x, y in (("1", 6.95, -0.2), ("2", 8.6, 1.08)):
        print_text(digit, f"label_{digit}", x, y, surface_z([plate], x, y), 0.46, PRINT, **tilt)
    line = [(8.42, 1.27), (8.2, 1.27), (6.82, 0.12), (6.82, -0.06)]
    finish(stroke(line, 0.05, 0, 0, surface_z([plate], 7.5, 0.7), closed=False), "label_line", PRINT)


def build_speaker(plate):
    holes = [(-7.96 + column * 0.342, -3.92 - row * 0.352) for row in range(5) for column in range(6)]
    holes += [(x, -4.27 - row * 0.352) for x in (-8.32, -5.9) for row in range(3)]
    finish(join([dots([(x, y)], 0.085, surface_z([plate], x, y) + 0.01) for x, y in holes]), "speaker_holes", RECESS)


def build_fittings():
    finish(slab(8.4, 3.68, -0.75, (0.45, 0.3, 0.26), 0.04), "power_switch", RED)
    finish(slab(-6.0, 3.8, -0.75, (1.3, 0.16, 0.36), 0.03), "link_port", METAL)
    finish(disc(-8.9, 3.34, -0.75, 0.5, 0.3, 0.03), "volume_wheel", KEY)
    lugs = [slab(side * x, -6.86, 0.02, (0.42, 0.2, 0.42), 0.04) for side in (-1, 1) for x in (5.55, 6.2)]
    finish(join(lugs), "strap_lugs", RECESS)
    doors = [slab(side * 7.2, -3.35, BACK, (3.9, 3.9, 0.06), 0.02) for side in (-1, 1)]
    finish(join(doors), "battery_doors", SHELL)


def main():
    start_empty_scene()
    plate = build_body()
    build_screen()
    build_dpad()
    build_buttons(plate)
    build_speaker(plate)
    build_fittings()
    export(output_path(), root="pad")


main()
