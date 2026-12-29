"""Builds the white Wii Remote with its Nunchuk and exports them as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_wii.py \
        -- Sources/OmniEmu/Resources/pad_wii.usdz

A word after the file name leaves the Nunchuk off: `remote` for the remote
alone (pad_wii_remote.usdz), `sideways` for it held with the d-pad on the
left (pad_wii_sideways.usdz), whose d-pad arms go by the way they point then.

The remote's face is measured on a rectified photo, its side and the
Nunchuk's profile are traced from side views in those photos' pixels. The
maker's wordmarks are left off. Units are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from handheldkit import (  # noqa: E402
    FUTURA, aim, circle, cross_outline, decal, even_shading, label, pockets, printing, prism,
    rounded_rect, tube,
)
from modelkit import MODEL_TO_BLENDER, disc, export, finish, join, output_path, slab, start_empty_scene  # noqa: E402
from partskit import build_cross, lathe  # noqa: E402
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve, subtract  # noqa: E402

SHELL = ("shell", (0.76, 0.77, 0.78), 0.3)
CONTROL = ("control", (0.7, 0.71, 0.72), 0.35)
STICK = ("stick", (0.62, 0.63, 0.62), 0.6)
CABLE = ("cable", (0.6, 0.61, 0.62), 0.5)
CLEAR = ("clear", (0.42, 0.43, 0.5), 0.12)
LETTER = ("letter", (0.75, 0.76, 0.8), 0.4)
PRINT = ("print", (0.25, 0.26, 0.28), 0.5)
BLUE = ("blue", (0.05, 0.42, 0.75), 0.4)
RED = ("red", (0.7, 0.03, 0.03), 0.4)
DARK = ("dark", (0.03, 0.03, 0.035), 0.4)

# --- Remote, centred on REMOTE_X ---
REMOTE_X = 3.1
FRONT = 1.5
WELL_FLOOR = FRONT - 0.25
REMOTE_OUTLINE = rounded_rect(REMOTE_X, 0, 3.62, 14.8, 0.5)
DPAD, REACH, ARM = (REMOTE_X, 5.3), 0.93, 0.31
A_BUTTON, A_RADIUS = (REMOTE_X, 3.22), 0.58
ROUND_BUTTONS = {
    "button_minus": (REMOTE_X - 1.03, 0.83, 0.31),
    "button_home": (REMOTE_X, 0.83, 0.31),
    "button_plus": (REMOTE_X + 1.03, 0.83, 0.31),
    "button_1": (REMOTE_X, -3.03, 0.41),
    "button_2": (REMOTE_X, -4.4, 0.41),
}
POWER = (REMOTE_X - 0.97, 6.85)

# Side view, bottom of the remote on the left: pixels along and into it.
SIDE_SCALE = 129.7
REMOTE_BACK = [
    (-400, 432), (1200, 432), (1290, 414), (1370, 380), (1450, 332), (1530, 280), (1590, 250),
    (1650, 270), (1700, 293), (1780, 300), (2400, 300),
]
TRIGGER_PROFILE = [
    (1350, 372), (1385, 402), (1418, 422), (1437, 418), (1450, 392), (1475, 355), (1515, 322),
    (1560, 304), (1606, 298), (1606, 286), (1560, 262), (1450, 290),
]

# --- Nunchuk ---
NUNCHUK_X, NUNCHUK_Y = -3.1, 0.6
NUNCHUK_SCALE = 156
# The photo shows it upright; it is tipped so the stick faces the player.
NUNCHUK_TILT = math.radians(26)
NUNCHUK_PROFILE = [
    (330, 1880), (298, 1750), (282, 1600), (276, 1450), (281, 1300), (300, 1130), (335, 980),
    (385, 840), (450, 710), (530, 590), (620, 490), (730, 400), (850, 325), (960, 277), (1040, 262),
    (1100, 280), (1145, 325), (1190, 400), (1235, 490), (1275, 590), (1295, 700), (1298, 830),
    (1285, 915), (1230, 936), (1130, 965), (1040, 1030), (975, 1110), (940, 1200), (920, 1330),
    (900, 1450), (880, 1560), (850, 1680), (810, 1790), (750, 1890), (680, 1960), (600, 2010),
    (520, 2030), (450, 2012), (385, 1960),
]
# Edge of the glossy top cover, closed far outside the body.
COVER_EDGE = [
    (100, 2300), (330, 1900), (318, 1650), (330, 1430), (370, 1230), (440, 1000), (560, 790),
    (700, 610), (880, 455), (1040, 375), (1165, 345), (1400, 330), (1300, 0), (0, 0),
]
C_BUTTON, C_AIM = (1215, 472), (0.9, 0.43)
Z_PROFILE = [
    (1150, 612), (1330, 603), (1352, 640), (1384, 810), (1364, 832), (1240, 864), (1178, 858), (1166, 760),
]
STICK_BASE, STICK_AIM = (690, 520), (-0.55, 0.83)
# Half width of the Nunchuk seen from the front, by height.
NUNCHUK_WIDTH = ((-5.7, 0.62), (-4.6, 0.95), (-2.5, 1.27), (0.0, 1.6), (2.0, 1.86), (3.2, 1.91), (6.0, 1.9))


def nunchuk_turn(right, up):
    """Turns a photo direction into model (z, y)."""
    c, s = math.cos(NUNCHUK_TILT), math.sin(NUNCHUK_TILT)
    return -right * c + up * s, up * c + right * s


def nunchuk_point(px, py):
    z, y = nunchuk_turn((px - 785) / NUNCHUK_SCALE, (1146 - py) / NUNCHUK_SCALE)
    return z, y + NUNCHUK_Y


def side_point(px, py):
    return (px - 960) / SIDE_SCALE, FRONT - (py - 42) / SIDE_SCALE


BODY_CURVE = smooth_curve([nunchuk_point(*p) for p in NUNCHUK_PROFILE], 4)
COVER_CURVE = [nunchuk_point(*p) for p in COVER_EDGE]
Z_CURVE = [nunchuk_point(*p) for p in Z_PROFILE]
TRIGGER_CURVE = smooth_curve([side_point(*p) for p in TRIGGER_PROFILE], 4)
SEAM = 0.045


def remote_back(y):
    along, depth = zip(*(side_point(*p) for p in REMOTE_BACK))
    kernel = [np.interp(y + shift, along, depth) for shift in (-0.2, -0.1, 0, 0.1, 0.2)]
    return sum(kernel) / len(kernel)


def b_trigger(x, y, z):
    profile = polygon_distance(TRIGGER_CURVE, *np.broadcast_arrays(y, z))
    return intersect(profile, np.abs(x - REMOTE_X) - 1.12, 0.1)


def remote(x, y, z):
    outline = polygon_distance(REMOTE_OUTLINE, x[..., 0], y[..., 0])[..., None]
    solid = intersect(outline, z - FRONT, 0.16)
    solid = intersect(solid, remote_back(y) - z, 0.55)
    wells = [cross_outline(*DPAD, REACH, ARM), circle(*A_BUTTON, A_RADIUS), circle(*POWER, 0.24)]
    wells += [circle(*place) for place in ROUND_BUTTONS.values()]
    solid = subtract(solid, pockets(x, y, z, wells, WELL_FLOOR, 0.04), 0.03)
    home = circle(*ROUND_BUTTONS["button_home"][:2], 0.4)
    solid = subtract(solid, pockets(x, y, z, [home, circle(*POWER, 0.33)], FRONT - 0.06, 0), 0.03)
    seam = np.maximum(np.abs(z - FRONT + 0.72) - 0.035, -0.07 - outline)
    solid = subtract(solid, seam, 0.02)
    door = np.abs(np.maximum(np.abs(y + 2.72) - 4.45, z - FRONT + 1.92)) - 0.035
    solid = subtract(solid, np.maximum(door, np.minimum(-0.06 - outline, z - remote_back(y) - 0.07)), 0.02)
    return subtract(solid, b_trigger(x, y, z) - 0.05, 0.03)


def nunchuk(x, y, z):
    profile = polygon_distance(BODY_CURVE, *np.broadcast_arrays(z[0], y[0]))[None]
    heights, widths = zip(*NUNCHUK_WIDTH)
    sides = np.abs(x - NUNCHUK_X) - np.interp(y - NUNCHUK_Y, heights, widths)
    # The head is round from the front as well.
    head = np.hypot(x - NUNCHUK_X, y - NUNCHUK_Y - 3.35) - 1.93
    sides = np.where(y - NUNCHUK_Y > 3.35, np.maximum(sides, head), sides)
    return intersect(profile, sides, 1.0)


def z_trigger(x, y, z):
    profile = polygon_distance(Z_CURVE, *np.broadcast_arrays(z[0], y[0]))[None]
    return intersect(profile, np.abs(x - NUNCHUK_X) - 1.0, 0.16)


def stick_frame():
    """Base point of the stick and its axis, in model space."""
    z, y = nunchuk_point(*STICK_BASE)
    dz, dy = nunchuk_turn(*STICK_AIM)
    return (NUNCHUK_X, y, z), (0, dy, dz)


def gate(x, y, z):
    """Octagonal recess around the stick."""
    (cx, cy, cz), (_, ny, nz) = stick_frame()
    along = (y - cy) * ny + (z - cz) * nz
    across = (y - cy) * nz - (z - cz) * ny
    side = x - cx
    turned = [np.abs(side * math.cos(a) + across * math.sin(a)) for a in (math.pi / 8 * k for k in (1, 3, 5, 7))]
    return np.maximum(np.maximum.reduce(turned) - 0.98, -0.3 - along)


def build_remote():
    low, high = (REMOTE_X - 2.05, -7.7, -1.8), (REMOTE_X + 2.05, 7.7, 1.75)
    body = finish(mesh_field(remote, low, high, 0.05, 12_500), "body", SHELL)
    even_shading(body)
    low, high = (REMOTE_X - 1.4, 2.7, -1.75), (REMOTE_X + 1.4, 5.4, 0.1)
    finish(mesh_field(b_trigger, low, high, 0.05, 1_800), "button_b", CONTROL)
    build_remote_face(body)
    finish(slab(REMOTE_X, 7.39, 0.45, (2.5, 0.06, 1.0), 0.02), "infrared_window", DARK)


def build_remote_face(body):
    build_cross(*DPAD, FRONT, REACH, ARM, CONTROL, rise=0.28)
    for name, dx, dy in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        width, height = (0.05, 0.3) if dx == 0 else (0.3, 0.05)
        bar = rounded_rect(DPAD[0] + dx * 0.6, DPAD[1] + dy * 0.6, width, height, 0.02)
        decal(bar, bpy.data.objects[f"dpad_{name}"], PRINT)
    dome = [(A_RADIUS * math.cos(a), 0.14 + 0.1 * math.sin(a)) for a in np.linspace(0, math.pi / 2, 9)[:-1]]
    cap = finish(lathe([(A_RADIUS, -0.24)] + dome + [(0.02, 0.24)], *A_BUTTON, FRONT), "button_a", CLEAR)
    label("A", *A_BUTTON, 0.5, cap, LETTER, font=FUTURA)
    for name, (x, y, radius) in ROUND_BUTTONS.items():
        rise = 0.05 if name == "button_home" else 0.15
        cap = finish(prism(circle(x, y, radius), WELL_FLOOR, FRONT + rise, 0.06), name, CONTROL)
        if name in ("button_1", "button_2"):
            label(name[-1], x, y, 0.42, cap, PRINT, font=FUTURA)
        elif name != "button_home":
            decal(rounded_rect(x, y, 0.26, 0.045, 0.01), cap, PRINT)
        if name == "button_plus":
            decal(rounded_rect(x, y, 0.045, 0.26, 0.01), cap, PRINT)
    build_home_symbol(cap=bpy.data.objects["button_home"])
    power = finish(prism(circle(*POWER, 0.24), WELL_FLOOR, FRONT + 0.03, 0.05), "power", CONTROL)
    build_power_symbol(power)
    label("POWER", POWER[0], 6.38, 0.19, body, PRINT, font=FUTURA)
    label("HOME", REMOTE_X, 0.27, 0.21, body, PRINT, font=FUTURA)
    holes = [
        prism(circle(REMOTE_X + column * 0.27, -0.37 - row * 0.275, 0.035 if row in (0, 5) else 0.055, 16),
              FRONT - 0.03, FRONT + 0.004)
        for row in range(6) for column in (-1, 0, 1)
    ]
    finish(join(holes), "speaker", DARK)
    for index in range(4):
        decal(rounded_rect(REMOTE_X - 1.02 + index * 0.68, -5.52, 0.18, 0.18, 0.01), body, DARK, 0.005)


def build_home_symbol(cap):
    x, y, _ = ROUND_BUTTONS["button_home"]
    decal([(x, y + 0.19), (x - 0.2, y + 0.02), (x + 0.2, y + 0.02)], cap, BLUE)
    decal(rounded_rect(x, y - 0.06, 0.28, 0.2, 0.01), cap, BLUE)
    decal(rounded_rect(x, y - 0.05, 0.09, 0.09, 0.01), cap, CONTROL, 0.018)


def build_power_symbol(cap):
    x, y = POWER
    sweep = np.linspace(math.radians(125), math.radians(415), 25)
    ring = [
        (x + r * math.cos(a), y + r * math.sin(a))
        for r, turn in ((0.14, sweep), (0.105, sweep[::-1])) for a in turn
    ]
    z = FRONT + 0.03
    finish(prism(ring, z - 0.03, z + 0.012), "legend_power_ring", RED, cap)
    finish(prism(rounded_rect(x, y + 0.09, 0.035, 0.16, 0.01), z - 0.03, z + 0.012), "legend_power_bar", RED, cap)


def build_nunchuk():
    low = (NUNCHUK_X - 2.2, NUNCHUK_Y - 6.4, -3.6)
    high = (NUNCHUK_X + 2.2, NUNCHUK_Y + 6.4, 3.6)
    pz, py = nunchuk_point(*C_BUTTON)
    cz, cy = nunchuk_turn(*C_AIM)

    def hollowed(x, y, z):
        solid = subtract(nunchuk(x, y, z), gate(x, y, z), 0.05)
        return subtract(solid, z_trigger(x, y, z) - 0.05, 0.04)

    def cover_side(y, z):
        return polygon_distance(COVER_CURVE, *np.broadcast_arrays(z[0], y[0]))[None]

    def cover(x, y, z):
        return intersect(hollowed(x, y, z), cover_side(y, z) + SEAM / 2, 0.06)

    def base(x, y, z):
        return intersect(hollowed(x, y, z), SEAM / 2 - cover_side(y, z), 0.06)

    even_shading(finish(mesh_field(cover, low, high, 0.045, 6_000), "nunchuk_cover", SHELL))
    even_shading(finish(mesh_field(base, low, high, 0.045, 6_000), "nunchuk", SHELL))
    z_cap = finish(mesh_field(z_trigger, low, high, 0.05, 1_800), "button_z", CONTROL)
    dome = [(0.55 * math.cos(a), 0.12 + 0.24 * math.sin(a)) for a in np.linspace(0, 1.5, 9)]
    c_cap = finish(aim(lathe([(0.55, -0.4)] + dome, 0, 0, 0), (NUNCHUK_X, py, pz), (0, cy, cz)), "button_c", CONTROL)
    printing(
        "C", NUNCHUK_X, py + cy * 0.365, pz + cz * 0.365, 0.42, PRINT, c_cap,
        roll=math.pi, font=FUTURA, normal=(0, cy, cz),
    )
    mz, my = nunchuk_point(1368, 725)
    nz, ny = nunchuk_turn(0.98, 0.18)
    printing("Z", NUNCHUK_X, my, mz, 0.5, PRINT, z_cap, roll=math.pi, font=FUTURA, normal=(0, ny, nz))
    build_nunchuk_stick()


def build_nunchuk_stick():
    base, axis = stick_frame()
    dome = [(0.72, -0.35), (0.72, -0.1), (0.6, 0.08), (0.5, 0.16), (0.02, 0.18)]
    finish(aim(lathe(dome, 0, 0, 0), base, axis), "ball_stick", CONTROL)
    cap = [
        (0.52, -0.2), (0.52, 0.62), (0.72, 0.68), (0.85, 0.76), (0.88, 0.84), (0.84, 0.92),
        (0.72, 0.96), (0.64, 0.95), (0.6, 0.91), (0.3, 0.89), (0.02, 0.88),
    ]
    finish(aim(lathe(cap, 0, 0, 0), base, axis), "stick", STICK)


def build_cable():
    """From the tail of the Nunchuk round to the plug under the remote."""
    tail_z, tail_y = nunchuk_point(440, 2020)
    down_z, down_y = nunchuk_turn(0.0, -1.0)
    rings = [
        aim(disc(0, 0, 0, 0.34 - k * 0.025, 0.2, 0.04),
            (NUNCHUK_X, tail_y + down_y * k * 0.28, tail_z + down_z * k * 0.28), (0, down_y, down_z))
        for k in range(5)
    ]
    path = [
        (NUNCHUK_X, tail_y, tail_z),
        (NUNCHUK_X, tail_y + down_y * 1.4, tail_z + down_z * 1.4),
        (NUNCHUK_X, -8.6, 0.2), (NUNCHUK_X + 0.6, -10.4, 0.2), (0.0, -10.9, 0.2), (REMOTE_X - 0.5, -10.7, 0.2),
        (REMOTE_X, -10.0, 0.2), (REMOTE_X, -9.0, 0.2),
    ]
    finish(join(rings + [tube(path, 0.17)]), "cable", CABLE)
    grip = prism(rounded_rect(REMOTE_X, -8.35, 1.6, 1.95, (0.1, 0.1, 0.4, 0.4)), -0.3, 0.75, 0.12)
    finish(grip, "plug", SHELL)


def turn_sideways():
    """Turns the finished remote a quarter left, keeping every part's
    origin where it was in the part."""
    turn = MODEL_TO_BLENDER @ Matrix.Rotation(math.pi / 2, 4, "Z") @ MODEL_TO_BLENDER.inverted()
    for obj in bpy.data.objects:
        obj.data.transform(turn)
        obj.location = turn @ obj.location
    held = {"up": "left", "left": "down", "down": "right", "right": "up"}
    arms = {name: bpy.data.objects[f"dpad_{name}"] for name in held}
    for name, arm in arms.items():
        arm.name = arm.data.name = f"turning_{name}"
    for name, arm in arms.items():
        arm.name, arm.data.name = f"dpad_{held[name]}", f"dpad_{held[name]}_mesh"


def main():
    variant = sys.argv[sys.argv.index("--") + 2:]
    start_empty_scene()
    build_remote()
    if not variant:
        build_nunchuk()
        build_cable()
    elif variant == ["sideways"]:
        turn_sideways()
    elif variant != ["remote"]:
        raise SystemExit(f"unknown variant {variant}")
    export(output_path(), root="pad")


main()
