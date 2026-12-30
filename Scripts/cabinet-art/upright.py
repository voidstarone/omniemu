"""The shape that the upright cabinets for one screen share: a hooded screen
between two side panels edged with T-moulding, a marquee above it and a
leaning panel with a coin slot below it.

Heights are as in cabinet_art.py: 0 is the middle of the screen. Everything is
drawn as the camera sees it, so that a cabinet may be cut in the middle
without its two parts looking askew. `SoloCabinetArt` in LibretroPlayerLib
holds the same sizes.
"""

import math
from collections.abc import Callable
from dataclasses import dataclass

import bpy
import numpy as np

from cabinet_art import (
    HALF_H, LIGHTS_OUT, Picture, blur, box, coin_slot, cover, grain, light, material, noise, screen_distance, sheet,
    textured,
)

HEIGHT, VIEW_UP = 11.8, -0.1  # of the picture
FADE = 1.05  # all of it outside what a display must show
BEZEL_WIDTH, SIDE_WIDTH = 0.62, 0.50  # beside the screen
TRIM_WIDTH = 0.17  # of the side
SPEAKERS = (3.06, 3.46)
MARQUEE = (3.52, 4.62)
PANEL_TOP, PANEL_LIP = -3.12, -4.92
SLOT_Y, SLOT_SCALE = -4.06, 0.85
BOTTOM, TOP = -6.2, 4.74  # of the body's map


@dataclass(frozen=True)
class Design:
    """What tells one upright from another."""
    half_w: float  # of the opening
    width: float  # of the picture
    swell: float  # of the glass, 0 for a cabinet that is cut to size
    body: tuple
    trim: tuple
    speakers: tuple
    panel: tuple
    # What is printed on the panel: takes x, y and the colour so far.
    print_panel: Callable
    # Few, on a cabinet whose middle is cut.
    scratches: int
    seed: int

    @property
    def outline(self): return self.half_w + BEZEL_WIDTH + SIDE_WIDTH

    @property
    def picture(self): return Picture(self.width, HEIGHT, 0, VIEW_UP, self.half_w, self.swell, FADE)

    def screen(self, x, y): return screen_distance(x, y, self.half_w, self.swell)


def panel_depth(y):
    """It rises towards the player."""
    down = np.clip(PANEL_TOP - np.maximum(y, PANEL_LIP), 0, None)
    return 0.45 + 0.75 * down


def side_depth(y):
    """The side panels stand before everything, most at the marquee and the
    panel."""
    up = np.clip((y - 2.4) / 1.1, 0, 1)
    down = np.clip((-2.6 - y) / 1.6, 0, 1)
    ease = lambda t: t * t * (3 - 2 * t)
    return 0.75 + 0.75 * ease(up) + 1.35 * ease(down)


def heights(design, x, y, cell):
    ax = np.abs(x)
    # The hood, black and deep, slopes back to the glass.
    slope = np.maximum((ax - design.half_w) / 0.5, (np.abs(y) - HALF_H) / 0.24)
    body = np.clip(slope, 0, 1) * 0.42
    # The speakers' board leans forward up to the marquee.
    up = (y - SPEAKERS[0]) / (SPEAKERS[1] - SPEAKERS[0])
    body = np.where(up > 0, np.maximum(body, 0.42 + 0.55 * np.clip(up, 0, 1)), body)
    lip = 0.16 * np.exp(-((y - PANEL_TOP + 0.02) / 0.05) ** 2)
    front = panel_depth(y) - 1.2 * np.clip(PANEL_LIP - y, 0, None)
    body = np.where(y < PANEL_TOP + 0.06, np.maximum(body, front + lip), body)

    side = ax - (design.outline - SIDE_WIDTH)
    rim = design.outline - ax
    board = side_depth(y)
    # The moulding is round, and stands out from the board beside it.
    across = np.clip(np.minimum(side, TRIM_WIDTH - side) / (TRIM_WIDTH / 2), 0, 1)
    corner = np.clip(rim / 0.08, 0, 1)
    board = np.where(
        side < TRIM_WIDTH, board + 0.09 * np.sqrt(across * (2 - across)), board - 0.10 * (1 - np.sqrt(corner * (2 - corner)))
    )
    body = np.where(side > 0, board, body)
    body = np.where(rim > 0, body, LIGHTS_OUT)

    opening = design.screen(x, y)
    body = np.where(opening > 0, np.where(opening > 0.03, -0.25, -0.5), body)
    return blur(body, 0.018 / cell), side, rim


def paint(design, x, y, step):
    shape = x.shape
    height, side, rim = heights(design, x, y, step)
    cloud = noise(shape, (420, 420), design.seed)
    fine = noise(shape, (10, 10), design.seed + 2, 2)
    color = np.empty(shape + (3,))
    color[:] = (0.0125, 0.0122, 0.013)
    rough = 0.56 + 0.05 * noise(shape, (150, 150), design.seed + 1) + 0.02 * fine

    def lay(cover_map, tone, roughness=None):
        nonlocal color, rough
        color = color * (1 - cover_map[..., None]) + np.asarray(tone) * cover_map[..., None]
        if roughness is not None:
            rough = rough * (1 - cover_map) + roughness * cover_map

    between = cover(-side, 0.01)
    speakers = between * cover(y - SPEAKERS[0], 0.012)
    lay(speakers, design.speakers, 0.55)
    # Behind the board: rows of holes.
    for center in (-1, 1):
        across, along = x - center * 0.8, y - sum(SPEAKERS) / 2
        near = np.maximum(np.abs(across) - 0.44, np.abs(along) - 0.13)
        hole = 0.026 - np.hypot((across + 0.05) % 0.1 - 0.05, (along + 0.05) % 0.1 - 0.05)
        lay(cover(hole, 0.012) * (near < 0), (0.004, 0.004, 0.004), 0.8)
    lay(between * cover(PANEL_TOP - y, 0.012), design.panel, 0.5)
    panel = between * cover(PANEL_TOP - 0.06 - y, 0.012)
    printed = design.print_panel(x, y, color)
    color = color * (1 - panel[..., None]) + printed * panel[..., None]
    lay(cover(side, 0.01), design.body, 0.45)
    lay(cover(side, 0.01) * cover(TRIM_WIDTH - side, 0.01), design.trim, 0.42)
    color *= (1 + 0.08 * cloud + 0.03 * fine)[..., None]

    # Dirt keeps to the hollows, and what sticks out is rubbed pale.
    solid = np.where(rim > 0, height, 0)
    bend = blur(solid, 0.05 / step) - solid
    valid = cover(np.minimum(rim, -design.screen(x, y)) - 0.06, 0.04)
    patchy = np.clip(0.55 + 0.6 * noise(shape, (80, 80), design.seed + 3), 0, 1)
    lay(np.clip(bend * 9, 0, 0.45) * valid * patchy, (0.020, 0.016, 0.014), 0.68)
    lay(0.015 * panel * np.clip(0.6 + 0.5 * cloud, 0, 1), (0.42, 0.39, 0.35), 0.62)

    random = np.random.default_rng(design.seed + 4)
    marks = np.zeros(shape)
    for _ in range(design.scratches):
        cx = random.uniform(-design.outline, design.outline)
        cy = random.uniform(-4.8, -3.2) if random.random() < 0.7 else random.uniform(-3, 3.4)
        angle, length = random.normal(0.2, 0.7), random.exponential(0.18) + 0.03
        points = np.linspace(0, 1, max(8, int(length / step * 1.5)))
        i = ((cy + points * length * math.sin(angle) + 0.02 * np.sin(points * 3) - BOTTOM) / step).astype(int)
        j = ((cx + points * length * math.cos(angle) - x.min()) / step).astype(int)
        keep = (i > 0) & (i < shape[0] - 1) & (j > 0) & (j < shape[1] - 1)
        marks[i[keep], j[keep]] = np.maximum(marks[i[keep], j[keep]], random.uniform(0.08, 0.35) * np.sin(points[keep] * math.pi))
    marks = np.clip(blur(marks, 0.7) * 1.4, 0, 0.4) * valid
    lay(marks, color * 0.4 + 0.22, 0.6)
    lay(cover(design.screen(x, y) + 0.02, 0.01), (0.004, 0.004, 0.005), 0.25)
    return height, np.clip(color, 0, 1), np.clip(rough, 0.05, 1)


def body(design, step):
    reach = design.outline + 0.08
    x, y = np.meshgrid(np.arange(-reach, reach + step / 2, step), np.arange(BOTTOM, TOP + step / 2, step))
    z, color, rough = paint(design, x, y, step)
    plastic = textured("body", color, rough)
    grain(plastic, 16, 0.14, 0.015)
    sheet("body", x, y, z, plastic, seen=design.picture)


def marquee(design, print_marquee, glow=0.27):
    """A print lit from behind by a tube, held by two metal strips."""
    half, step = design.half_w + BEZEL_WIDTH + 0.02, 0.008
    x, y = np.meshgrid(np.arange(-half, half + step / 2, step), np.arange(*MARQUEE, step))
    up = (y - MARQUEE[0]) / (MARQUEE[1] - MARQUEE[0])
    lamp = 0.55 + 0.45 * np.exp(-((up - 0.5) / 0.40) ** 2)
    print_ = print_marquee(x, up) * lamp[..., None]
    sheet("marquee", x, y, np.full(x.shape, 1.05), textured("marquee print", print_, None, glow=glow), seen=design.picture)
    metal = material("strip", (0.035, 0.034, 0.034), 0.5)
    grain(metal, 30, 0.15, 0.01)
    for low in (MARQUEE[0] - 0.07, MARQUEE[1]):
        gx, gy = np.meshgrid(np.linspace(-half, half, 40), np.linspace(low, low + 0.07, 12))
        t = np.linspace(-1, 1, 12)[:, None]
        sheet("strip", gx, gy, 1.12 + 0.05 * np.sqrt(1 - 0.9 * t * t) + 0 * gx, metal, seen=design.picture)


def on_panel(design, x, y, lift=0.0):
    return design.picture.seen_at(x, y, float(panel_depth(np.array(y))) + lift)


def slot(design):
    leather = material("bezel", (0.030, 0.030, 0.034), 0.40)
    grain(leather, 10, 1.0, 0.055)
    coin_slot("coin", 0, SLOT_Y, leather, panel_depth, design.picture, SLOT_SCALE)


def room(design):
    """The lights are the same at both sides, or a cut would show."""
    dark = material("room", (0.012, 0.012, 0.014), 0.7)
    grain(dark, 20, 0.4, 0.03)
    box("wall", (-16, -14, -2.4), (16, 14, -1.75), dark)
    light("ceiling", (0, 15, 13), (0, 0, 0), (26, 5), 1750, (1, 0.94, 0.86))
    for side in (-1, 1):
        light("window", (side * 24, 5, 17), (0, 0, 0), (9, 11), 1050, (0.88, 0.92, 1))
    light("bounce", (0, -13, 15), (0, -1, 0), (26, 9), 480, (1, 0.90, 0.80))
    glow = light("game", (0, 0, 0.02), (0, 0, 9), (2 * design.half_w - 1, 4.8), 30, (0.80, 0.90, 1))
    glow.visible_camera = False
    world = bpy.data.worlds.new("room")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.055, 0.056, 0.062, 1)
    bpy.context.scene.world = world


def assemble(design, print_marquee, details, percent):
    """`details` adds what only this cabinet has."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    body(design, 0.0125 if percent > 50 else 0.02)
    marquee(design, print_marquee)
    details(design)
    room(design)


def build(design, print_marquee, details, target, percent, samples):
    assemble(design, print_marquee, details, percent)
    design.picture.render(target, percent, samples)
