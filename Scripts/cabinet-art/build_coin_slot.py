"""Builds a coin slot on the panel of build_upright.py's cabinet and renders it
alone.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_coin_slot.py \
        -- slot.png [percent] [samples]

The panel shows around it and fades out at the edges, so that the player can
lay it anywhere on the cabinet's own. `SoloCabinetArt.upright` in
LibretroPlayerLib holds the same sizes.
"""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import upright  # noqa: E402
from build_upright import DESIGN, print_marquee  # noqa: E402
from cabinet_art import add_noise, arguments, load, save  # noqa: E402

PART = (-0.65, 0.65, -4.86, -3.36)  # left, right, low, high
SOFT = 0.05  # over how much its edges fade


def main():
    target, percent, samples = arguments(sys.argv)
    upright.assemble(DESIGN, print_marquee, upright.slot, percent)
    source = target + ".raw.png"
    DESIGN.picture.shoot(source, percent, samples, PART)
    pixels = load(source)
    add_noise(pixels)
    rows, columns = pixels.shape[:2]
    x = (np.arange(columns) + 0.5) / columns * (PART[1] - PART[0])
    y = (np.arange(rows) + 0.5) / rows * (PART[3] - PART[2])
    x, y = np.meshgrid(np.minimum(x, x[::-1]), np.minimum(y, y[::-1]))
    pixels[..., 3] = np.clip(x / SOFT, 0, 1) * np.clip(y / SOFT, 0, 1)
    save(target, pixels)


main()
