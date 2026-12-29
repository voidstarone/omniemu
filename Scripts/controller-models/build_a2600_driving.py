"""Builds the Atari 2600 CX20 driving controller and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_a2600_driving.py \
        -- Sources/OmniEmu/Resources/pad_a2600_driving.usdz

The housing is in atariknobkit.py.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from atarikit import ROUNDED_FONT, printed  # noqa: E402
from atariknobkit import SILVER, build  # noqa: E402
from modelkit import export, finish, output_path, slab, start_empty_scene  # noqa: E402

ORANGE = ("fire_orange", (0.9, 0.33, 0.03), 0.3)


def print_label(center, z):
    x, y = center
    printed("driving", x - 0.55, y, z, 0.58, "label_text", SILVER, font=ROUNDED_FONT)
    # A plain racing car seen from above.
    for dx, dy, size in (
        (1.15, 0.0, (0.2, 1.1, 0.02)), (1.15, 0.5, (0.66, 0.12, 0.02)), (1.15, -0.52, (0.58, 0.12, 0.02)),
        (1.15, -0.15, (0.36, 0.34, 0.02)),
        (0.88, 0.24, (0.15, 0.28, 0.02)), (1.42, 0.24, (0.15, 0.28, 0.02)),
        (0.86, -0.28, (0.18, 0.3, 0.02)), (1.44, -0.28, (0.18, 0.3, 0.02)),
    ):
        finish(slab(x + dx, y + dy, z + 0.006, size, 0.003), "label_car", ORANGE)


def main():
    start_empty_scene()
    build(ORANGE, print_label)
    export(output_path(), root="pad")


main()
