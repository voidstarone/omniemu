"""Builds the Neo Geo Pocket Color and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_ngpc.py \
        -- Sources/OmniEmu/Resources/pad_ngpc.usdz

Traced from a straight-on photo of the front, in that photo's pixels; the
handheld is 13 cm wide. The colour is the launch Platinum Blue.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, output_path, start_empty_scene  # noqa: E402
from ngpkit import Handheld, build_handheld  # noqa: E402
from tracekit import Trace  # noqa: E402

COLOR = Handheld(
    px=Trace((962, 614), 142.5),
    outline=[
        (36, 49, 32), (400, 40, 200), (1500, 42, 200), (1884, 55, 32),
        (1889, 1010, 70), (1790, 1125, 100), (1400, 1172, 300), (960, 1186, 400), (520, 1172, 300),
        (130, 1122, 100), (35, 1005, 70),
    ],
    window=[(503, 90, 40), (1420, 90, 40), (1422, 990, 45), (960, 1004, 400), (503, 990, 45)],
    mask=(962, 561, 408, 386),
    screen=(965, 568, 343, 324),
    ridge=962,
    stick=(296, 515),
    well_radius=132,
    collar_radius=160,
    stick_radius=106,
    buttons={"button_a": (1535, 517), "button_b": (1710, 397)},
    button_radius=60,
    letters={"A": (1480, 357), "B": (1623, 262)},
    option=(1706, 163),
    option_text=(1573, 163),
    power=(191, 244),
    power_text=(193, 159),
    lamp=(368, 247),
    speaker=((231, 825), 31.5, 31.5),
    dimples=((1511, 766), (115, -10), (0, 115)),
    rails=(72, 1850),
    half_depth=(1.05, 1.95),
    shell=("shell", (0.205, 0.24, 0.42), 0.4),
    trim=("trim", (0.012, 0.012, 0.014), 0.35),
    printing=("printing", (0.07, 0.085, 0.19), 0.5),
    clear_caps=True,
    flat_back=False,
    stick_rise=0.35,
    contrast_wheel=False,
)


def main():
    start_empty_scene()
    build_handheld(COLOR)
    export(output_path(), root="pad")


main()
