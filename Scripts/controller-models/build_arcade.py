"""Builds a one-player arcade control panel and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_arcade.py \
        -- Sources/OmniEmu/Resources/pad_arcade.usdz

The parts and what they are measured from are in arcadekit.py.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from arcadekit import build_buttons, build_case, build_stick  # noqa: E402
from modelkit import export, output_path, start_empty_scene  # noqa: E402


def main():
    start_empty_scene()
    panel = build_case()
    build_stick()
    build_buttons(panel)
    export(output_path(), root="pad")


main()
