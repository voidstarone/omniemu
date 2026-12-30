"""Builds the front of the cabinet for every arcade game without one of its
own, and renders it with a see-through screen for the player to draw behind.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_upright.py \
        -- cabinet.png [percent] [samples]

It is as wide as a 16:9 game needs. For the others the player takes a piece
out at each side of the middle (`SoloCabinetArt.upright` in LibretroPlayerLib
says where), so nothing between the speakers and the screen's corners may change
from left to right, nor may the light. The marquee is blank, as on every
cabinet: the player prints the words on it. The panel is blank too, as the player puts
build_coin_slot.py's slot there once for everybody who can play.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import upright  # noqa: E402
from cabinet_art import HALF_H, arguments, cover, noise  # noqa: E402

STRIPES = ((0.62, 0.40, 0.05), (0.60, 0.17, 0.015), (0.40, 0.016, 0.014))


def print_panel(x, y, color):
    """Stripes from side to side."""
    color = color.copy()
    for i, tone in enumerate(STRIPES):
        mask = cover(0.045 - np.abs(y + 4.38 + 0.13 * i), 0.010)[..., None]
        color = color * (1 - mask) + np.array(tone) * mask
    return color


def print_marquee(x, up):
    """Dark in the middle, for the words, between the same stripes."""
    print_ = np.empty(x.shape + (3,))
    print_[:] = (0.030, 0.022, 0.050)
    for i, tone in enumerate(STRIPES):
        for at in (0.05 + 0.065 * i, 0.95 - 0.065 * i):
            mask = cover(0.024 - np.abs(up - at), 0.008)[..., None]
            print_ = print_ * (1 - mask) + np.array(tone) * 1.5 * mask
    return print_ * (1 + 0.05 * noise(x.shape, (60, 300), 9))[..., None]


DESIGN = upright.Design(
    half_w=HALF_H * 16 / 9, width=18.0, swell=0, body=(0.02, 0.02, 0.021), trim=(0.40, 0.016, 0.014),
    speakers=(0.016, 0.016, 0.017), panel=(0.018, 0.0175, 0.019), print_panel=print_panel, scratches=0, seed=45,
)
if __name__ == "__main__":
    upright.build(DESIGN, print_marquee, lambda design: None, *arguments(sys.argv))
