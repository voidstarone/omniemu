"""Builds one player's half of an arcade dance stage as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_dance_stage.py \
        -- Sources/OmniEmu/Resources/pad_arcade_dance_stage.usdz

Modelled on a photo of a Dance Dance Revolution stage: nine steel plates, the
four at the sides with a lit arrow, pink for left and right and blue for up and
down, each with a dark grille bowing in from the middle plate. The rail behind
the player is left out, as it would hide the arrows. The buttons, on the machine
itself at the cabinet's front, are on a box at the far edge.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cabinetkit import BLACK, HOLE, STEEL, WHITE, block, named_button, numbered_button  # noqa: E402
from modelkit import export, finish, join, output_path, start_empty_scene  # noqa: E402
from nintendokit import circle, plate, rounded_box, strokes  # noqa: E402
from partskit import lathe  # noqa: E402
from sdfkit import polygon_distance  # noqa: E402
from segakit import mark  # noqa: E402

FLOOR = ("stage_steel", (0.36, 0.355, 0.33), 0.38)
EDGE = ("stage_edge", (0.2, 0.2, 0.19), 0.4)
PINK = ("arrow_pink", (0.85, 0.09, 0.27), 0.3)
BLUE = ("arrow_blue", (0.01, 0.3, 0.72), 0.3)
PITCH, HALF = 9.6, 4.7
TOP = 0.0
# Up the way to the far edge; the other arrows are this one turned.
ARROW = [(0, 3.1), (3.0, 0.2), (1.45, 0.2), (1.45, -2.6), (-1.45, -2.6), (-1.45, 0.2), (-3.0, 0.2)]
ARROWS = {"up": (0, 1, 0, BLUE), "down": (0, -1, 180, BLUE), "left": (-1, 0, 90, PINK), "right": (1, 0, -90, PINK)}


def turned(points, degrees, cx, cy):
    c, s = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))
    return [(cx + x * c - y * s, cy + x * s + y * c) for x, y in points]


def square(cx, cy, half=HALF, radius=0.12):
    return rounded_box(cx - half, cy - half, cx + half, cy + half, radius)


def build_floor():
    reach = PITCH * 1.5 + 0.9
    block("stage", square(0, 0, reach, 0.5), -2.6, TOP - 0.25, EDGE, 0.2, 0.2, 3_000)
    for index, (column, row) in enumerate(((-1, 1), (1, 1), (0, 0), (-1, -1), (1, -1))):
        finish(plate([square(column * PITCH, row * PITCH)], TOP - 0.4, TOP, 0.05), f"plate_{index}", FLOOR)
    screws = [
        lathe([(0.24, -0.02), (0.22, 0.07), (0.02, 0.11)], column * PITCH + dx * 4.1, row * PITCH + dy * 4.1, TOP, 12)
        for column in (-1, 0, 1) for row in (-1, 0, 1) for dx in (-1, 1) for dy in (-1, 1)
    ]
    finish(join(screws), "screws", STEEL)


def build_arrow(name, column, row, turn, spec):
    cx, cy = column * PITCH, row * PITCH
    panel = finish(plate([square(cx, cy)], TOP - 0.4, TOP, 0.05), f"dpad_{name}", spec)
    # The grille on the side of the middle plate: a slice of a circle.
    bow = [(5.9 * math.sin(a), -HALF - 3.6 + 5.9 * math.cos(a)) for a in np.linspace(-0.9, 0.9, 24)]
    bow = [(x, y) for x, y in bow if y > -HALF + 0.3]
    grille = [(bow[0][0], -HALF + 0.05)] + bow + [(bow[-1][0], -HALF + 0.05)]
    mark([turned(grille, turn, cx, cy)], f"grille_{name}", HOLE, panel)
    rim = [(x * 1.035, (y + HALF + 3.6) * 1.035 - HALF - 3.6) for x, y in bow[1:-1]]
    mark(strokes(turned(rim, turn, cx, cy), 0.36), f"grille_rim_{name}", STEEL, panel)
    # Dots that fade out of the grille and the far corners, as printed.
    shape = [(x * 0.92, y * 0.92 + 0.95) for x, y in ARROW]
    dots = []
    for u in np.arange(-4.2, 4.3, 0.6):
        for v in np.arange(-1.8, 4.3, 0.6):
            size = 0.34 - 0.075 * min(math.hypot(u - side * 4.4, v + 2.4) for side in (-1, 1))
            if size > 0.06 and polygon_distance(shape, np.array(u), np.array(v)) > size + 0.2:
                dots.append(turned(circle(u, v, size, 8), turn, cx, cy))
    mark(dots, f"dots_{name}", HOLE, panel)
    mark(strokes(turned(shape, turn, cx, cy), 0.26, closed=True), f"legend_dpad_{name}", WHITE, panel)


def build_buttons():
    y, front = PITCH * 1.5 + 5.4, 1.2
    box = block("button_box", rounded_box(-15.3, y - 4.0, 15.3, y + 4.0, 0.8), -2.6, front, BLACK, 0.4, 0.14, 4_000)
    for index in range(6):
        numbered_button(index + 1, -12.4 + 3.6 * index, y + 0.3, front, 1.6)
    for name, x in (("coin", 9.2), ("start", 12.9)):
        named_button(name, x, y + 0.5, front, box, 1.5)


def main():
    start_empty_scene()
    build_floor()
    for name, (column, row, turn, spec) in ARROWS.items():
        build_arrow(name, column, row, turn, spec)
    build_buttons()
    export(output_path(), root="pad")


main()
