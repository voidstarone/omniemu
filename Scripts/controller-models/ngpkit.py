"""The shell and controls shared by both Neo Geo Pocket handhelds.

A `Handheld` holds everything that differs between them, measured in the
pixels of a straight-on photo; `build_handheld` turns it into named parts.
"""

from dataclasses import dataclass

import numpy as np
from mathutils import Vector

from modelkit import disc, finish, join, slab
from partskit import lathe, surface_z
from sdfkit import intersect, mesh_field, smoothstep, subtract
from tracekit import Trace, box, clean, plate, print_on, region, rounded, settle, split

BLACK = ("black", (0.008, 0.008, 0.009), 0.4)
MASK = ("mask", (0.003, 0.003, 0.004), 0.25)
LAMP = ("lamp", (0.16, 0.012, 0.01), 0.3)
SCREEN = ("screen", (0.2, 0.205, 0.195), 0.3)
LABEL = ("label", (0.42, 0.42, 0.44), 0.4)
SMOKE = ("smoke", (0.055, 0.05, 0.058), 0.2)
GLINT = ("glint", (0.2, 0.19, 0.21), 0.3)
FONT = "/System/Library/Fonts/Supplemental/Arial.ttf"

PARTING = 0.15
RIDGE_SLOPE = 0.36
RIDGE_SOFTNESS = 0.4
RAIL_STEP = 0.05
SOCKET_Z = -0.15
LEDGE = -0.68
HUMP_EDGE = 0.215  # of the case's width


@dataclass(frozen=True)
class Handheld:
    px: Trace
    outline: list          # (x, y, corner radius)
    window: list           # (x, y, corner radius)
    mask: tuple            # centre x, y, half width, half height
    screen: tuple
    ridge: float           # row where the face starts sloping to the bottom
    stick: tuple
    well_radius: float
    collar_radius: float
    stick_radius: float
    buttons: dict
    button_radius: float
    letters: dict
    option: tuple
    option_text: tuple
    power: tuple
    power_text: tuple
    lamp: tuple
    speaker: tuple         # first hole, column step, row step
    dimples: tuple         # first bump, step along a row, step down a column
    rails: tuple           # columns of the side grooves, or None
    half_depth: tuple      # face and back distance from the middle
    shell: tuple
    trim: tuple
    printing: tuple
    clear_caps: bool
    flat_back: bool
    stick_rise: float      # height of the thumb stick over the face
    contrast_wheel: bool

    def polygon(self, corners):
        points = self.px.outline([(x, y) for x, y, _ in corners])
        return rounded(points, [self.px.length(r) for _, _, r in corners])

    def panel(self, spec, radius):
        cx, cy, half_width, half_height = spec
        size = self.px.length(half_width), self.px.length(half_height)
        return box(*self.px(cx, cy), *size, radius)


class Shell:
    """Signed distance fields of the case."""

    def __init__(self, unit):
        self.unit = unit
        self.face, back = unit.half_depth
        self.back = -back
        self.outline = unit.polygon(unit.outline)
        low, high = np.min(self.outline, axis=0), np.max(self.outline, axis=0)
        self.width, self.height = high - low
        self.bottom = low[1]
        self.ridge = unit.px(0, unit.ridge)[1]

    def front_height(self, x, y):
        # The slope eases in over RIDGE_SOFTNESS.
        below = np.clip(self.ridge + RIDGE_SOFTNESS / 2 - y, 0, None)
        eased = np.minimum(below, RIDGE_SOFTNESS)
        below = below - eased + eased**2 / (2 * RIDGE_SOFTNESS)
        surface = self.face - RIDGE_SLOPE * below
        if self.unit.rails is None:
            return surface
        left, right = (self.unit.px(rail, 0)[0] for rail in self.unit.rails)
        outside = np.maximum(left - x, x - right)
        return surface - RAIL_STEP * smoothstep(-0.03, 0.03, outside)

    def back_height(self, x, y):
        """The back, cut away in the middle for the cartridge at the top and
        for the fingers at the bottom. On the colour model the cut runs all
        the way through, between two battery humps."""
        edge = HUMP_EDGE * self.width
        middle = 1 - smoothstep(edge - 0.15, edge + 0.15, np.abs(x))
        up = y / self.height
        slot = smoothstep(0.285, 0.3, up)
        scoop = smoothstep(-0.21, -0.4, up)
        if self.unit.flat_back:
            return self.back + middle * (0.85 * slot + 0.75 * scoop)
        return self.back + middle * (0.7 + 0.35 * slot + 0.3 * scoop)

    def body(self, x, y, z):
        walls = region(self.outline, x, y)
        front = intersect(walls, z - self.front_height(x, y), 0.22)
        # The rear third steps in, leaving a ledge around the case.
        back = walls + 0.05 * (z < PARTING) + 0.17 * smoothstep(LEDGE + 0.03, LEDGE - 0.03, z)
        return intersect(np.maximum(front, back), self.back_height(x, y) - z, 0.3)

    def pockets(self, x, y, z):
        px = self.unit.px
        cx, cy = px(*self.unit.stick)
        distance = np.hypot(x - cx, y - cy)
        inner, outer = px.length(self.unit.well_radius), px.length(self.unit.collar_radius)
        funnel = (distance - inner) * 0.8 - (z - (self.face - 0.8 * (outer - inner))) * 0.6
        well = np.maximum(np.minimum(distance - inner, funnel), self.face - 0.5 - z)
        angle = np.arctan2(y - cy, x - cx)
        nearest = angle - np.round(angle / (np.pi / 4)) * (np.pi / 4)
        notch = np.maximum(np.abs(np.sin(nearest)) * distance - 0.05, distance - outer - 0.04)
        well = np.minimum(well, np.maximum(notch, self.face - 0.22 - z))
        ox, oy = px(*self.unit.option)
        option = np.hypot(x - ox, y - oy) - px.length(45)
        bx, by = px(*self.unit.power)
        half = px.length(36)
        power = np.hypot(np.maximum(np.abs(x - bx) - px.length(34), 0), y - by) - half
        lx, ly = px(*self.unit.lamp)
        lamp = np.hypot(x - lx, y - ly) - px.length(28)
        shallow = np.maximum(np.minimum(np.minimum(option, power), lamp), self.face - 0.14 - z)
        return np.minimum(well, shallow)

    def field(self, x, y, z):
        return subtract(self.body(x, y, z), self.pockets(x, y, z), 0.03)


def build_shell(unit, shell):
    corners = np.array(shell.outline)
    low = (*(corners.min(axis=0) - 0.2), shell.back - 0.2)
    high = (*(corners.max(axis=0) + 0.2), shell.face + 0.2)
    whole = clean(mesh_field(shell.field, low, high, 0.04, 33_000), 0.4)
    front, back = split(whole, (0, 0, PARTING), (0, 0, 1), 0.03)
    settle(finish(back, "body_back", unit.shell))
    return settle(finish(front, "body", unit.shell))


def socket(x, y, face, radius):
    """Crisp round recess with a flat floor, lining the sculpted one."""
    return lathe([
        (radius + 0.07, -0.3), (radius + 0.07, 0.004), (radius, 0.004), (radius - 0.015, -0.015),
        (radius - 0.03, -0.12), (0.02, -0.12),
    ], x, y, face)


def build_window(unit, shell):
    top = shell.face + 0.03
    finish(plate([unit.polygon(unit.window)], top, 0.3, 0.02), "window", unit.trim)
    finish(plate([unit.panel(unit.mask, 0.06)], top + 0.006, 0.02), "window_mask", MASK)
    finish(plate([unit.panel(unit.screen, 0.02)], top + 0.012, 0.02), "screen", SCREEN)


def build_stick(unit, shell):
    x, y = unit.px(*unit.stick)
    r = unit.px.length(unit.stick_radius)
    base = shell.face + unit.stick_rise - 0.77
    skirt = unit.px.length(unit.well_radius) - 0.03
    finish(lathe([(skirt, -0.2), (skirt, 0), (r, 0.06), (0.02, 0.06)], x, y, shell.face - 0.35), "stick_skirt", BLACK)
    profile = [
        (r, 0), (r, 0.22), (r * 0.96, 0.32), (r * 0.86, 0.42), (r * 0.82, 0.62), (r * 0.78, 0.72),
        (r * 0.7, 0.77), (r * 0.6, 0.765), (r * 0.52, 0.74), (0.02, 0.73),
    ]
    stick = finish(lathe(profile, x, y, base), "stick", SMOKE if unit.clear_caps else BLACK)
    if unit.clear_caps:
        # The switch post shows through the clear cap.
        finish(slab(x, y, base + 0.73, (0.24, 0.24, 0.03), 0.005), "legend_stick", GLINT, stick)


def build_buttons(unit, shell):
    r = unit.px.length(unit.button_radius)
    cap = [(r, -0.1), (r, 0.12), (r * 0.97, 0.18), (r * 0.88, 0.225), (r * 0.7, 0.235), (0.02, 0.235)]
    for name, pixel in unit.buttons.items():
        x, y = unit.px(*pixel)
        rim = [(r + 0.05, -0.1), (r + 0.05, 0.03), (r, 0.05), (0.02, 0.05)]
        finish(lathe(rim, x, y, shell.face), f"rim_{name}", BLACK)
        button = finish(lathe(cap, x, y, shell.face), name, BLACK)
        if unit.clear_caps:
            for size, spec, lift in ((0.62, SMOKE, 0.237), (0.2, GLINT, 0.243)):
                dot = disc(x, y, shell.face + lift - 0.01, r * size, 0.02, 0.002)
                finish(dot, f"legend_{name}", spec, button)
    x, y = unit.px(*unit.option)
    finish(socket(x, y, shell.face, unit.px.length(45)), "option_socket", unit.shell)
    finish(lathe([(0.21, -0.15), (0.21, 0.07), (0.17, 0.11), (0.02, 0.12)], x, y, shell.face), "button_option", BLACK)
    x, y = unit.px(*unit.power)
    half_width, half_height = unit.px.length(57), unit.px.length(25)
    well = box(x, y, unit.px.length(71), unit.px.length(37), unit.px.length(37))
    lip = box(x, y, unit.px.length(80), unit.px.length(46), unit.px.length(46))
    finish(plate([lip, well], shell.face + 0.004, 0.14), "power_socket", unit.shell)
    finish(plate([box(x, y, half_width, half_height, half_height)], shell.face + 0.06, 0.25, 0.04), "power", BLACK)


def build_face_details(unit, shell, body):
    px = unit.px
    x, y = px(*unit.lamp)
    finish(socket(x, y, shell.face, px.length(29)), "lamp_socket", unit.shell)
    finish(disc(x, y, shell.face - 0.12, px.length(21), 0.08, 0.02), "power_lamp", LAMP)
    print_on("POWER", *px(*unit.power_text), 0.27, body, unit.printing, FONT)
    print_on("OPTION", *px(*unit.option_text), 0.27, body, unit.printing, FONT)
    for letter, pixel in unit.letters.items():
        print_on(letter, *px(*pixel), 0.36, body, unit.printing, FONT)
    (sx, sy), across, down = unit.speaker
    holes = [
        disc(*px(sx + column * across, sy + row * down), shell.face, 0.066, 0.02, 0.002, segments=16)
        for row in range(4) for column in range(5)
    ]
    finish(join(holes), "speaker", BLACK)
    (dx, dy), (rx, ry), (cx, cy) = unit.dimples
    bumps = []
    for row in range(3):
        for column in range(3):
            x, y = px(dx + column * rx + row * cx, dy + column * ry + row * cy)
            dome = [(0.085, -0.03), (0.075, 0.03), (0.045, 0.055), (0.01, 0.06)]
            bumps.append(lathe(dome, x, y, surface_z([body], x, y), 16))
    finish(join(bumps), "grip_bumps", unit.shell)


def build_back_details(unit, shell):
    """Battery doors, screw holes and the blank rating label."""
    width, height = shell.width, shell.height
    battery = plate([box(0.335 * width, 0.03 * height, 0.105 * width, 0.34 * height, 0.12)], 0.02, 0.04, 0.01)
    coin = disc(-0.345 * width, -0.2 * height, 0, 0.113 * width, 0.04, 0.01)
    label = plate([box(0, 0.035 * height, 0.185 * width, 0.165 * height, 0.1)], 0.01, 0.02)
    screws = join([
        disc(across * width, up * height, 0, 0.24, 0.02, 0.004, segments=24)
        for across, up in ((-0.28, 0.34), (-0.44, 0.0), (-0.25, -0.39), (0.255, -0.39))
    ])
    for part, name, z, spec in (
        (battery, "battery_door", shell.back, unit.shell),
        (coin, "coin_cell_door", shell.back, unit.shell),
        (screws, "screw_holes", shell.back, BLACK),
        (label, "label", shell.back + (0 if unit.flat_back else 0.7), LABEL),
    ):
        # Blender's -y is the model's +z.
        part.location.y = -z
        finish(part, name, spec)


def build_bottom_edge(unit, shell):
    """Volume and contrast wheels in their slots, and the two sockets."""
    def edge(across):
        outline = np.array(shell.outline)
        lower = outline[outline[:, 1] < 0]
        lower = lower[np.argsort(lower[:, 0])]
        return np.interp(across, lower[:, 0], lower[:, 1])

    wheels = [("volume_wheel", -0.14)] + ([("contrast_wheel", 0.165)] if unit.contrast_wheel else [])
    for name, across in wheels:
        x = across * shell.width
        finish(slab(x, edge(x) + 0.24, SOCKET_Z, (1.0, 0.44, 0.22), 0.03), name, BLACK)
    for name, across, radius in (("headphone_jack", -0.02, 0.24), ("power_jack", 0.06, 0.15)):
        x = across * shell.width
        socket_disc = disc(x, edge(x) + 0.05, SOCKET_Z, radius, 0.12, 0.02, normal=Vector((0, -1, 0)), segments=24)
        finish(socket_disc, name, BLACK)


def build_handheld(unit):
    shell = Shell(unit)
    body = build_shell(unit, shell)
    build_window(unit, shell)
    build_stick(unit, shell)
    build_buttons(unit, shell)
    build_face_details(unit, shell, body)
    build_back_details(unit, shell)
    build_bottom_edge(unit, shell)
