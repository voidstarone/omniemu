"""Builds the front of the first Time Crisis' cabinet, which one plays alone,
and renders it with a see-through screen for the player to draw behind.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_time_crisis.py \
        -- cabinet.png [percent] [samples]

After the machine on Namco's flyer: red, with yellow moulding, an orange board
above a black hood, and cards on how to play below it. The lettering is our
own, and so is the coin slot, which is there to be shot at.
`SoloCabinetArt.timeCrisis` in LibretroPlayerLib holds the same sizes.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import upright  # noqa: E402
from cabinet_art import HALF_W, arguments, cover, material, noise, rounded, shaded, text  # noqa: E402

RED = (0.47, 0.012, 0.010)
CARDS = ((-2.45, ("RELEASE PEDAL", "HIDE AND RELOAD")), (2.45, ("STEP ON PEDAL", "COME OUT AND SHOOT")))
CARD_Y, CARD = -3.98, (2.7, 1.0)


def print_panel(x, y, color):
    """Cards in blue and white, framed in yellow."""
    color = color.copy()
    for at, _ in CARDS:
        edge = rounded(x - at, y - CARD_Y, CARD, 0.06)
        for distance, tone in ((edge, (0.72, 0.47, 0.03)), (edge - 0.045, (0.020, 0.030, 0.20))):
            mask = cover(distance, 0.012)[..., None]
            color = color * (1 - mask) + np.array(tone) * mask
        band = (cover(edge - 0.045, 0.012) * cover(CARD_Y - 0.02 - y, 0.012))[..., None]
        color = color * (1 - band) + np.array((0.60, 0.57, 0.50)) * band
    return color


def print_marquee(x, up):
    """A burst of yellow in orange, with rays."""
    away = np.hypot(x / 2.5, (up - 0.5) / 0.62)
    burst = np.exp(-away ** 2)[..., None]
    print_ = np.array((0.80, 0.085, 0.008)) * (1 - burst) + np.array((0.98, 0.66, 0.04)) * burst
    angle = np.arctan2((up - 0.5) * 1.1, x)
    rays = (0.5 + 0.5 * np.cos(angle * 22)) ** 4 * np.exp(-away * 0.9) * np.clip(away * 1.5, 0, 1)
    print_ = print_ + (rays * 0.35)[..., None] * (np.array((1, 0.80, 0.20)) - print_)
    for line in (0.10, 0.90):
        mask = cover(0.018 - np.abs(up - line), 0.01)[..., None]
        print_ = print_ * (1 - mask) + np.array((0.95, 0.80, 0.50)) * mask
    # A crosshair behind the end of the title.
    px, py = x - 3.05, (up - 0.5) * 1.1
    ring = np.maximum(cover(0.020 - np.abs(np.hypot(px, py) - 0.36), 0.01), cover(0.012 - np.minimum(np.abs(px), np.abs(py)), 0.008) * (np.hypot(px, py) < 0.46))
    print_ = print_ * (1 - ring[..., None]) + np.array((0.40, 0.02, 0.01)) * ring[..., None]
    return print_ * (1 + 0.05 * noise(x.shape, (60, 300), 9))[..., None]


def details(design):
    upright.slot(design)
    seen = design.picture.seen_at
    halo = material("halo", (0.98, 0.95, 0.86), 0.5, glow=0.27)
    ink = material("title edge", (0.040, 0.012, 0.12), 0.5, glow=0.2)
    face = shaded("title", (0.10, 0.035, 0.42), (0.80, 0.84, 0.95), -0.30, 0.16, glow=0.27)
    for fatten, z, layer in ((0.105, 1.065, halo), (0.06, 1.08, ink), (0, 1.095, face)):
        x, y, z = seen(-0.1, sum(upright.MARQUEE) / 2 + 0.01, z)
        text("TIME CRISIS", x, y, z, 0.80, layer, "Arial Black.ttf", 0.28, 1.12, fatten)
    pale = material("card title", (0.75, 0.72, 0.64), 0.5)
    dark = material("card text", (0.020, 0.028, 0.16), 0.5)
    tilt = -math.atan(0.75) * 0.5
    for at, words in CARDS:
        for line, dy, size, tone in zip(words, (0.21, -0.24), (0.27, 0.205), (pale, dark)):
            text(line, *upright.on_panel(design, at, CARD_Y + dy, 0.03), size, tone, "Arial Bold.ttf", 0.0, 0.95, 0, tilt)


DESIGN = upright.Design(
    half_w=HALF_W, width=17.0, swell=0.05, body=RED, trim=(0.74, 0.46, 0.02), speakers=(0.72, 0.27, 0.015), panel=RED,
    print_panel=print_panel, scratches=130, seed=33,
)
upright.build(DESIGN, print_marquee, details, *arguments(sys.argv))
