"""Builds the Game Boy Color in teal and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_gbc.py \
        -- Sources/OmniEmu/Resources/pad_gbc.usdz

Positions are measured on rectified photos; the maker's wordmark is left
off. Units are centimetres.
"""

import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    FUTURA, NARROW, bowed_rect, circle, cross_outline, decal, dpad_arrows, even_shading, label,
    pockets, prism, rounded_rect,
)
from modelkit import disc, export, finish, join, output_path, slab, start_empty_scene  # noqa: E402
from partskit import build_cross  # noqa: E402
from sdfkit import (  # noqa: E402
    intersect, mesh_field, polygon_distance, smoothstep, subtract,
)

SHELL = ("shell", (0.004, 0.27, 0.32), 0.45)
MOULDED = ("moulded", (0.002, 0.17, 0.21), 0.5)
LENS = ("lens", (0.02, 0.022, 0.024), 0.2)
SCREEN = ("screen", (0.3, 0.33, 0.29), 0.3)
CONTROL = ("control", (0.022, 0.025, 0.03), 0.4)
ENGRAVED = ("engraved", (0.11, 0.12, 0.135), 0.6)
BLACK = ("black", (0.008, 0.008, 0.01), 0.6)
PRINT = ("print", (0.45, 0.55, 0.62), 0.5)
LED = ("led", (0.5, 0.05, 0.05), 0.3)

FRONT, BACK = 1.15, -1.15
WELL_FLOOR = FRONT - 0.3
OUTLINE = bowed_rect(7.8, 6.65, -6.65, 0.6, 0.42, 0.75)
LENS_OUTLINE = bowed_rect(7.0, 6.0, -0.23, 0.33, 0.28, 0.5)
DPAD, REACH, ARM = (-2.33, -2.45), 0.95, 0.35
DISH_RADIUS = 1.27
FACE_BUTTONS = {"button_b": ("B", 1.28, -2.62), "button_a": ("A", 2.68, -2.16)}
OVALS = {"button_select": (-0.6, -4.56), "button_start": (0.56, -4.56)}
BUTTON_RADIUS = 0.47
SPEAKER, SPEAKER_RADIUS = (2.5, -4.95), 1.2


def oval(x, y):
    return [(x + 0.37 * math.cos(math.tau * k / 40), y + 0.15 * math.sin(math.tau * k / 40)) for k in range(40)]


WELLS = [
    cross_outline(*DPAD, REACH, ARM),
    *(circle(x, y, BUTTON_RADIUS) for _, x, y in FACE_BUTTONS.values()),
    *(oval(x, y) for x, y in OVALS.values()),
]


def speaker_holes():
    rings = ((0, 1), (0.32, 6), (0.62, 12), (0.92, 18))
    return [
        (SPEAKER[0] + r * math.cos(math.tau * k / count), SPEAKER[1] + r * math.sin(math.tau * k / count))
        for r, count in rings for k in range(count)
    ]


def dish(x, y, z, center, radius, depth):
    """Shallow round recess."""
    return np.maximum(np.hypot(x - center[0], y - center[1]) - radius, FRONT - depth - z)


def back_height(x, y):
    """The cartridge and battery hump, which stops short of the edges."""
    sides = 1 - smoothstep(3.0, 3.75, np.abs(x))
    ends = smoothstep(-6.3, -5.7, y) * (1 - smoothstep(4.35, 4.75, y))
    return BACK - 0.42 * sides * ends


def shell(x, y, z):
    outline = polygon_distance(OUTLINE, x[..., 0], y[..., 0])[..., None]
    solid = intersect(intersect(outline, z - FRONT, 0.22), back_height(x, y) - z, 0.35)
    solid = subtract(solid, dish(x, y, z, DPAD, DISH_RADIUS, 0.06), 0.03)
    solid = subtract(solid, dish(x, y, z, SPEAKER, SPEAKER_RADIUS, 0.06), 0.03)
    solid = subtract(solid, pockets(x, y, z, WELLS, WELL_FLOOR), 0.03)
    seam = np.maximum(np.abs(z - 0.1) - 0.035, -0.07 - outline)
    solid = subtract(solid, seam, 0.02)
    door = np.abs(np.maximum(np.abs(x) - 2.75, np.abs(y + 3.4) - 2.1) + 0.2) - 0.035
    cartridge = np.maximum(np.abs(np.abs(x) - 2.85) - 0.035, np.abs(y - 1.9) - 2.9)
    return subtract(solid, np.maximum(np.minimum(door, cartridge), z + 1.45), 0.02)


def build_shell():
    low, high = (-4.2, -6.95, -1.85), (4.2, 6.95, 1.4)
    body = finish(mesh_field(shell, low, high, 0.05, 24_000), "body", SHELL)
    even_shading(body)
    for index, well in enumerate(WELLS):
        finish(prism(well, WELL_FLOOR - 0.05, WELL_FLOOR + 0.02), f"well_{index}", BLACK)
    holes = [prism(circle(x, y, 0.055, 12), FRONT - 0.1, FRONT - 0.052) for x, y in speaker_holes()]
    finish(join(holes), "speaker", BLACK)
    return body


def build_screen():
    lens = finish(prism(LENS_OUTLINE, FRONT - 0.1, FRONT + 0.02, 0.02), "lens", LENS)
    decal(rounded_rect(0, 3.24, 4.4, 4.08, 0.03), lens, SCREEN)
    label("POWER", -2.86, 3.65, 0.2, lens, PRINT, font=FUTURA)
    decal(circle(-3.15, 3.98, 0.1), lens, LED)
    for k in range(3):
        x = -2.92 + k * 0.2
        crescent = [(x + 0.09 * math.cos(a), 3.98 + 0.11 * math.sin(a)) for a in np.linspace(-1.4, 1.4, 9)]
        crescent += [(x + 0.03 * math.cos(a), 3.98 + 0.11 * math.sin(a)) for a in np.linspace(1.3, -1.3, 7)]
        decal(crescent, lens, PRINT)


def build_controls(body):
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.24)
    dpad_arrows(*DPAD, 0.62, 0.16, ENGRAVED)
    for name, (letter, x, y) in FACE_BUTTONS.items():
        cap = finish(prism(circle(x, y, BUTTON_RADIUS), WELL_FLOOR, FRONT + 0.24, 0.08, 4), name, CONTROL)
        label(letter, x, y, 0.62, cap, ENGRAVED, font=NARROW)
    for name, (x, y) in OVALS.items():
        finish(prism(oval(x, y), WELL_FLOOR, FRONT + 0.1, 0.09), name, CONTROL)
        label(name.removeprefix("button_").upper(), x, -5.07, 0.3, body, MOULDED, spacing=1.08)


def build_details(body):
    label("COMM.", -1.6, 6.27, 0.24, body, MOULDED)
    finish(slab(-1.9, 6.62, 0.35, (1.7, 0.1, 0.4), 0.03), "infrared_window", BLACK)
    finish(disc(3.52, 3.0, 0.1, 0.45, 0.2, 0.02), "volume_wheel", BLACK)
    screws = [disc(x, y, BACK + 0.02, 0.17, 0.08, 0.02) for x in (-3.4, 3.4) for y in (5.2,)]
    finish(join(screws), "screws", BLACK)


def main():
    start_empty_scene()
    body = build_shell()
    build_screen()
    build_controls(body)
    build_details(body)
    export(output_path(), root="pad")


main()
