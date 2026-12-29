"""Builds the original monochrome Neo Geo Pocket and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_ngp.py \
        -- Sources/OmniEmu/Resources/pad_ngp.usdz

Traced from a straight-on photo of the front, in that photo's pixels; the
handheld is 12.2 cm wide. The colour is the launch Carbon Black, without the
fine dot pattern printed on it.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import export, output_path, start_empty_scene  # noqa: E402
from ngpkit import Handheld, build_handheld  # noqa: E402
from tracekit import Trace  # noqa: E402

MONO = Handheld(
    px=Trace((958, 582), 152.0),
    outline=[
        (31, 31, 36), (400, 20, 200), (1500, 20, 200), (1886, 31, 36),
        (1887, 960, 70), (1800, 1088, 110), (1400, 1132, 300), (960, 1144, 400), (520, 1125, 300),
        (110, 1084, 110), (28, 960, 70),
    ],
    window=[(506, 56, 14), (1407, 56, 14), (1407, 908, 14), (960, 922, 400), (506, 908, 14)],
    mask=(956, 484, 440, 418),
    screen=(953, 485, 376, 350),
    ridge=925,
    stick=(306, 432),
    well_radius=146,
    collar_radius=172,
    stick_radius=104,
    buttons={"button_a": (1551, 497), "button_b": (1742, 367)},
    button_radius=68,
    letters={"A": (1551, 380), "B": (1741, 248)},
    option=(1755, 146),
    option_text=(1601, 147),
    power=(197, 146),
    power_text=(200, 77),
    lamp=(384, 150),
    speaker=((236, 761), 33.8, 33),
    dimples=((1516, 700), (123, -11), (0, 138)),
    rails=None,
    half_depth=(0.85, 1.55),
    shell=("shell", (0.036, 0.04, 0.05), 0.4),
    trim=("trim", (0.006, 0.006, 0.007), 0.25),
    printing=("printing", (0.16, 0.175, 0.21), 0.5),
    clear_caps=False,
    flat_back=True,
    stick_rise=0.22,
    contrast_wheel=True,
)


def main():
    start_empty_scene()
    build_handheld(MONO)
    export(output_path(), root="pad")


main()
