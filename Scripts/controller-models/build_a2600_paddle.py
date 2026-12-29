"""Builds the Atari 2600 CX30 paddle and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_a2600_paddle.py \
        -- Sources/OmniEmu/Resources/pad_a2600_paddle.usdz

The housing is in atariknobkit.py.
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import ROUNDED_FONT, printed  # noqa: E402
from atariknobkit import SILVER, build  # noqa: E402
from modelkit import disc, export, finish, output_path, slab, start_empty_scene  # noqa: E402
from tracekit import arc, plate  # noqa: E402

RED = ("fire_red", (0.82, 0.045, 0.02), 0.3)
YELLOW = ("racket_yellow", (0.75, 0.72, 0.12), 0.45)


def racket(x, y, z, turn, name):
    """A plain racket: a ring, two strings each way and a handle."""
    ring = plate([arc(x, y, 0.36, 0, 360, 32)[:-1], arc(x, y, 0.29, 0, 360, 32)[:-1]], z + 0.015, 0.03)
    finish(ring, f"{name}_ring", YELLOW)
    for offset in (-0.12, 0.0, 0.12):
        length = 2 * math.sqrt(0.32**2 - offset**2)
        for quarter in (0, math.pi / 2):
            angle = turn + quarter
            piece = slab(
                x - offset * math.sin(angle), y + offset * math.cos(angle), z + 0.004, (length, 0.03, 0.016), 0.002, angle
            )
            finish(piece, f"{name}_string", YELLOW)
    reach = 0.7
    finish(
        slab(x + reach * math.cos(turn), y + reach * math.sin(turn), z + 0.006, (0.72, 0.13, 0.02), 0.003, turn),
        f"{name}_handle", YELLOW,
    )


def print_label(center, z):
    x, y = center
    printed("paddle", x - 0.78, y, z, 0.6, "label_text", SILVER, font=ROUNDED_FONT)
    racket(x + 0.5, y + 0.36, z, math.radians(-50), "racket_left")
    racket(x + 1.32, y + 0.36, z, math.radians(-130), "racket_right")
    finish(disc(x + 0.45, y - 0.5, z + 0.004, 0.13, 0.016, 0.002, segments=24), "label_ball", YELLOW)


def main():
    start_empty_scene()
    build(RED, print_label)
    export(output_path(), root="pad")


main()
