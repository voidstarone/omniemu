"""Builds the arcade panel with a joystick for each hand as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade_twin_sticks.py \
        -- Sources/OmniEmu/Resources/pad_arcade_twin_sticks.usdz

The parts are the usual panel's (arcadekit.py); the sticks are as far apart as
on Robotron's, with the few buttons such games have between them.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import (  # noqa: E402
    FONT, PRINTING, RED, SMALL_BUTTONS, TOP, YELLOW, build_button, build_case, build_stick,
)
from cabinetkit import numbered_button  # noqa: E402
from modelkit import export, output_path, start_empty_scene  # noqa: E402
from tracekit import print_on  # noqa: E402

STICK_X, STICK_Y = 9.2, -0.8


def main():
    start_empty_scene()
    panel = build_case()
    for side, name in ((-1, "stick_left"), (1, "stick_right")):
        build_stick(name, (side * STICK_X, STICK_Y), RED)
    for index in range(4):
        numbered_button(index + 1, -2.1 + 4.2 * (index % 2), 0.2 - 4.0 * (index // 2), TOP, 1.72)
    for side, (name, (_, y, text)) in zip((-1, 1), SMALL_BUTTONS.items()):
        build_button(name, side * 2.1, y, 1.35, YELLOW)
        print_on(text, side * 2.1, y - 1.85, 0.62, panel, PRINTING, FONT)
    export(output_path(), root="pad")


main()
