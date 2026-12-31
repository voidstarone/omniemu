"""Builds the Nintendo DS Lite, opened, and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_nds.py \
        -- Sources/OmniEmu/Resources/pad_nds.usdz

Laid out after the console's published size, 13.3 by 7.4 cm closed, with the
maker's wordmarks left off. The lid is drawn opened flat, so that nothing
hides the controls. The stylus stands on the touch screen and moves like a
stick. Units are centimetres.
"""

import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    NARROW, circle, cross_outline, decal, label, printing, prism, rounded_rect,
)
from modelkit import at, export, finish, join, output_path, start_empty_scene  # noqa: E402
from partskit import build_cross, lathe  # noqa: E402

SHELL = ("shell", (0.78, 0.79, 0.8), 0.35)
FACE = ("face", (0.7, 0.71, 0.72), 0.5)
CONTROL = ("control", (0.86, 0.87, 0.88), 0.4)
BEZEL = ("bezel", (0.025, 0.025, 0.028), 0.3)
SCREEN = ("screen", (0.16, 0.18, 0.2), 0.25)
TOUCH = ("touch", (0.22, 0.25, 0.28), 0.25)
PRINT = ("print", (0.25, 0.26, 0.28), 0.5)
BLACK = ("black", (0.01, 0.01, 0.012), 0.6)
STYLUS = ("stylus", (0.9, 0.9, 0.92), 0.4)

WIDTH, HEIGHT = 13.3, 7.3
FRONT, BACK = 0.55, -0.55
# The halves meet at the hinge, at the model's middle.
LOWER, UPPER = -3.85, 3.85
PICTURE = (6.1, 4.6)
SCREEN_Y = -3.75
DPAD, REACH, ARM = (-5.0, -3.05), 0.95, 0.33
FACE_CENTER, SPREAD, BUTTON_RADIUS = (5.0, -3.05), 0.68, 0.34
FACE_BUTTONS = {"button_x": ("X", 0, 1), "button_b": ("B", 0, -1), "button_y": ("Y", -1, 0), "button_a": ("A", 1, 0)}
SMALL_BUTTONS = {"button_start": ("START", 4.35, -5.35), "button_select": ("SELECT", 4.35, -6.05)}
MICROPHONE = (0, 0)


def build_half(name, y):
    shell = finish(prism(rounded_rect(0, y, WIDTH, HEIGHT, 0.85), BACK, FRONT, 0.22, 5), name, SHELL)
    decal(rounded_rect(0, y, WIDTH - 0.7, HEIGHT - 0.7, 0.6), shell, FACE)
    return shell


def build_screen(name, y, spec):
    frame = finish(prism(rounded_rect(0, y, PICTURE[0] + 0.6, PICTURE[1] + 0.5, 0.15), FRONT - 0.1, FRONT + 0.04, 0.02), f"frame_{name}", BEZEL)
    decal(rounded_rect(0, y, *PICTURE, 0.03), frame, spec)


def build_hinge():
    knuckles = []
    for x, length in ((-4.9, 2.9), (0, 6.3), (4.9, 2.9)):
        barrel = lathe([(0.02, -length / 2), (0.4, -length / 2), (0.45, -length / 2 + 0.05), (0.45, length / 2 - 0.05), (0.4, length / 2), (0.02, length / 2)], 0, 0, 0)
        barrel.matrix_world = Matrix.Translation(at(x, 0, 0.1)) @ Matrix.Rotation(math.pi / 2, 4, "Y")
        knuckles.append(barrel)
    finish(join(knuckles), "hinge", SHELL)


def build_microphone():
    x, y = MICROPHONE
    finish(prism(rounded_rect(x, y, 1.3, 0.42, 0.2), 0.3, 0.66, 0.06), "microphone", CONTROL)
    hole = bpy.data.objects["microphone"]
    for offset in (-0.25, 0, 0.25):
        decal(circle(x + offset, y, 0.06), hole, BLACK)
    label("MIC.", x, -0.62, 0.22, bpy.data.objects["body"], PRINT)


def build_controls(body):
    finish(prism(cross_outline(*DPAD, REACH + 0.06, ARM + 0.06), FRONT - 0.1, FRONT + 0.03), "well_dpad", BLACK)
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.24)
    for name, (letter, dx, dy) in FACE_BUTTONS.items():
        x, y = FACE_CENTER[0] + dx * SPREAD, FACE_CENTER[1] + dy * SPREAD
        finish(prism(circle(x, y, BUTTON_RADIUS + 0.05), FRONT - 0.1, FRONT + 0.03), f"well_{name}", BLACK)
        cap = finish(prism(circle(x, y, BUTTON_RADIUS), FRONT - 0.2, FRONT + 0.22, 0.08, 4), name, CONTROL)
        label(letter, x, y, 0.42, cap, PRINT, font=NARROW)
    for name, (text, x, y) in SMALL_BUTTONS.items():
        finish(prism(circle(x, y, 0.24), FRONT - 0.1, FRONT + 0.03), f"well_{name}", BLACK)
        finish(prism(circle(x, y, 0.2), FRONT - 0.2, FRONT + 0.16, 0.05), name, CONTROL)
        label(text, x + 0.85, y, 0.26, body, PRINT)


def build_shoulders():
    """At the edge beside the hinge, in reach of the index fingers."""
    for side, suffix, letter in ((-1, "left", "L"), (1, "right", "R")):
        x = side * 5.55
        cap = prism(rounded_rect(x, -0.42, 2.1, 0.75, (0.35, 0.35, 0.1, 0.1)), BACK + 0.08, FRONT + 0.14, 0.1, 4)
        finish(cap, f"shoulder_{suffix}", CONTROL)
        printing(letter, x, -0.42, FRONT + 0.142, 0.42, PRINT, cap, font=NARROW)


def build_speakers(lid):
    for side in (-1, 1):
        for row in range(3):
            for column in range(3):
                decal(circle(side * 5.0 + (column - 1) * 0.42, UPPER + (row - 1) * 0.42, 0.09), lid, BLACK)


def build_stylus():
    """Its origin is the tip, which it leans around."""
    pen = lathe([
        (0.02, 0), (0.07, 0.02), (0.1, 0.12), (0.24, 0.75), (0.25, 0.8), (0.25, 5.0), (0.2, 5.15), (0.02, 5.2),
    ], 0, 0, 0)
    lean = Vector((0, 0, 1)).rotation_difference(Vector((0.5, -0.45, 0.74)).normalized()).to_matrix().to_4x4()
    pen.data.transform(lean)
    pen.matrix_world = Matrix.Translation(at(0.9, SCREEN_Y + 0.2, FRONT + 0.07)) @ Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
    finish(pen, "stylus", STYLUS)


def main():
    start_empty_scene()
    body = build_half("body", LOWER)
    lid = build_half("lid", UPPER)
    build_hinge()
    build_screen("top", UPPER, SCREEN)
    build_screen("touch", SCREEN_Y, TOUCH)
    build_microphone()
    build_shoulders()
    build_controls(body)
    build_speakers(lid)
    build_stylus()
    export(output_path(), root="pad")


main()
