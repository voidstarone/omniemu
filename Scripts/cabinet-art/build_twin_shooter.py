"""Builds the front of a twin light gun cabinet, red at the left and blue at
the right, and renders it with see-through screens for the player to draw
behind.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_twin_shooter.py \
        -- cabinet.png [percent] [samples]

Shaped after a photo of a Time Crisis II cabinet, with lettering of our own
and a coin console that is higher up than the real one and has buttons to
shoot at.
One unit is a hundredth of a 1080-line display's height. The screens lie at
depth 0, where sizes are what a player sees; `CabinetArt.twinShooter` in
LibretroPlayerLib holds the same ones.

Each shell is a height map, blurred a little, because the real one is a
moulding: its facets meet in soft creases. What is printed on it, and its
wear, are painted in a texture of the same layout.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cabinet_art import (  # noqa: E402
    HALF_H, HALF_W, LIGHTS_OUT, Picture, arguments, blur, box, cover, grain, inside, light, material, noise,
    screen_distance, shaded, sheet, text, textured,
)

WIDTH, HEIGHT = 19.2, 16.0  # of the picture
CENTER = 5.0  # of each screen, from the middle
PICTURE = Picture(WIDTH, HEIGHT, CENTER, view_up=0.35)

BUTTON = (0.86, -4.45, 0.41)  # beside the middle, height, radius

LEFT, RIGHT, BOTTOM, TOP = -5.1, 5.1, -5.2, 4.8  # of a shell's map


# --- Maps -------------------------------------------------------------------

def grid(step):
    xs = np.arange(LEFT, RIGHT + step / 2, step)
    ys = np.arange(BOTTOM, TOP + step / 2, step)
    return np.meshgrid(xs, ys)


STRIP = [(-3.62, 4.0), (3.62, 4.0), (3.42, 3.5), (-3.42, 3.5)]
SLAB = [(-3.3, -3.55), (3.3, -3.55), (3.95, -4.78), (-3.95, -4.78)]
WEDGES = [
    [(4.2, 4.08), (4.72, 3.8), (4.36, 2.55), (4.24, 2.55)],
    [(4.26, -2.72), (4.38, -2.72), (4.8, -4.1), (4.28, -4.72)],
]
SCREWS = [(4.62, 1.55), (4.62, -1.55), (4.82, 4.22), (4.83, -4.55)]


def heights(x, y, cell):
    ax, ay = np.abs(x), np.abs(y)
    slope = np.maximum((ax - HALF_W) / 0.62, (ay - HALF_H) / 0.6)
    frame = np.clip(slope, 0, 1) * 0.62
    above = 0.62 + np.clip(y - HALF_H - 0.6, 0, None) * 0.55
    below = 0.62 + np.clip(-y - HALF_H - 0.6, 0, None) * 0.7
    body = np.where(slope < 1, frame, np.where(y > 0, above, below))
    # The pillars: planes that rise outwards, and towards the four corners.
    flare = np.clip(ay - 1.75, 0, None)
    rising = 0.35 + (ax - 4.0) * 1.5 + flare * 0.62
    # From nothing at the glass, or they would stand in front of it.
    rising = np.minimum(rising, (ax - HALF_W) * 2.4)
    crown = 0.92 + flare * 0.52
    body = np.maximum(body, np.minimum(rising, crown))
    # A step down along the outer edge, where it is bolted on.
    edge = 4.72 + 0.25 * np.clip((ay - 1.75) / 1.25, 0, 1)
    flange = (edge - ax < 0.24) & (ay < 1.95)
    body = np.where(flange, np.minimum(body, 0.62), body)
    for sx, sy in SCREWS:
        body -= 0.16 * cover(0.15 - np.hypot(ax - sx, y - sy), 0.03)
    for wedge in WEDGES:
        body -= 0.035 * cover(inside(ax, y, wedge), 0.03)
    for panel in (STRIP, SLAB):
        body -= 0.05 * cover(inside(x, y, panel), 0.03)
    body = blur(body, 0.032 / cell)
    # The outline: horns at the corners, lower between them.
    roof = 4.12 + 0.30 * np.clip((ax - 3.78) / 0.34, 0, 1)
    rim = np.minimum(np.minimum(edge - ax, roof - y), y + 4.98)
    body -= 0.10 * np.clip(1 - rim / 0.10, 0, 1) ** 2
    body = np.where(rim > 0, body, LIGHTS_OUT)
    # The glass, set back, with a dark gap around it.
    glass = -0.30 + 0.10 * (1 - (x / HALF_W) ** 2) * (1 - (y / HALF_H) ** 2)
    opening = screen_distance(x, y)
    body = np.where(opening > 0, np.where(opening > 0.03, glass, -0.5), body)
    return blur(body, 0.012 / cell), rim


def paint(base, seed):
    """Colour and roughness of a shell."""
    step = 0.005
    x, y = grid(step)
    ax = np.abs(x)
    shape = x.shape
    color = np.empty(shape + (3,))
    color[:] = base
    cloud = noise(shape, (500, 500), seed)
    color *= (1 + 0.07 * cloud)[..., None]
    rough = 0.42 + 0.05 * noise(shape, (180, 180), seed + 1) + 0.02 * noise(shape, (12, 12), seed + 2, 2)

    def lay(cover_map, tone, roughness=None):
        nonlocal color, rough
        color = color * (1 - cover_map[..., None]) + np.asarray(tone) * cover_map[..., None]
        if roughness is not None:
            rough = rough * (1 - cover_map) + roughness * cover_map

    # Sun-bleached and dusty towards the top, handled at the bottom.
    lay(0.05 * np.clip((y - 3) / 1.5, 0, 1), (0.5, 0.47, 0.42))

    # The printed panels: black, with light streaks that spread downwards.
    random = np.random.default_rng(11)
    for panel, narrow, wide in ((STRIP, 3.42, 3.62), (SLAB, 3.3, 3.95)):
        y_top, y_bottom = panel[0][1], panel[2][1]
        down = np.clip((y - y_top) / (y_bottom - y_top), 0, 1)
        half = narrow + (wide - narrow) * (down if panel is SLAB else 1 - down)
        t = x / half
        ground = np.zeros(shape + (3,))
        ground[:] = (0.012, 0.010, 0.011)
        streaks = np.zeros(shape)
        for _ in range(46):
            at, width = random.uniform(-0.97, 0.97), random.choice([0.0015, 0.002, 0.003, 0.005, 0.009], p=[.3, .3, .2, .12, .08])
            strength = random.uniform(0.12, 0.5) if width < 0.004 else random.uniform(0.5, 0.85)
            fade = 0.35 + 0.65 * np.clip((1 - down if random.random() < 0.5 else down) * 1.5, 0, 1)
            streaks = np.maximum(streaks, strength * fade * cover(width - np.abs(t - at), 0.0016))
        tint = np.array((0.78, 0.68, 0.66)) * 0.85 + np.asarray(base) * 0.3
        glow = 0.10 * np.exp(-((down - 0.95) / 0.35) ** 2)
        ground = ground + np.asarray(base) * glow[..., None]
        ground = ground * (1 - streaks[..., None]) + tint * streaks[..., None]
        mask = cover(inside(x, y, panel) - 0.035, 0.008)
        color = color * (1 - mask[..., None]) + ground * mask[..., None]
        rough = rough * (1 - mask) + (0.5 + 0.04 * cloud) * mask

    # Stickers, faded to cream towards one end.
    for wedge in WEDGES:
        ys = [corner[1] for corner in wedge]
        along = np.clip((y - min(ys)) / (max(ys) - min(ys)), 0, 1)
        mask = cover(inside(ax, y, wedge) - 0.03, 0.008)
        sticker = np.array((0.80, 0.47, 0.03)) * (1 - along[..., None]) + np.array((0.78, 0.62, 0.22)) * along[..., None]
        sticker *= (1 + 0.05 * cloud)[..., None]
        color = color * (1 - mask[..., None]) + sticker * mask[..., None]
        rough = rough * (1 - mask) + 0.45 * mask

    # Wear: dirt keeps to the hollows, edges are rubbed pale.
    height, rim = heights(x, y, step)
    solid = np.where(rim > 0, height, 0)
    bend = blur(solid, 0.05 / step) - solid
    valid = cover(np.minimum(rim, -screen_distance(x, y)) - 0.12, 0.05)
    patchy = np.clip(0.55 + 0.6 * noise(shape, (90, 90), seed + 3), 0, 1)
    lay(np.clip(bend * 16, 0, 0.5) * valid * patchy, (0.03, 0.022, 0.018), 0.65)
    lay(np.clip(-bend * 9, 0, 0.22) * valid * patchy, np.asarray(base) * 0.55 + 0.25, 0.55)
    around = np.exp(-np.clip(-screen_distance(x, y), 0, None) / 0.09)
    lay(0.55 * around * patchy, (0.015, 0.012, 0.012), 0.7)

    # Scratches and scuffs, most of them near the hands.
    random = np.random.default_rng(seed + 4)
    marks = np.zeros(shape)
    rows, columns = shape
    for _ in range(150):
        low = random.random() < 0.6
        cx, cy = random.uniform(-4.9, 4.9), random.uniform(-4.9, -2.9) if low else random.uniform(-2.9, 4.5)
        angle, length = random.normal(0.15, 0.6), random.exponential(0.22) + 0.04
        points = np.linspace(0, 1, max(8, int(length / step * 1.5)))
        px = cx + points * length * math.cos(angle)
        py = cy + points * length * math.sin(angle) + 0.03 * np.sin(points * 3) * random.normal()
        i = ((py - BOTTOM) / step).astype(int)
        j = ((px - LEFT) / step).astype(int)
        keep = (i > 0) & (i < rows - 1) & (j > 0) & (j < columns - 1)
        marks[i[keep], j[keep]] = np.maximum(marks[i[keep], j[keep]], random.uniform(0.1, 0.45) * np.sin(points[keep] * math.pi))
    marks = np.clip(blur(marks, 0.7) * 1.5, 0, 0.5)
    lay(marks * valid, np.asarray(base) * 0.4 + 0.3, 0.6)

    lay(cover(screen_distance(x, y) + 0.02, 0.01), (0.004, 0.004, 0.005), 0.25)
    return np.clip(color, 0, 1), np.clip(rough, 0.05, 1)


# --- Objects ------------------------------------------------------------------

def shell(center, base, label, seed, step):
    x, y = grid(step)
    z, _ = heights(x, y, step)
    color, rough = paint(base, seed)
    plastic = textured(label, color, rough)
    grain(plastic, 9, 0.10, 0.02)
    sheet(label + " shell", x + center, y, z, plastic)

    screw = material("screw", (0.32, 0.31, 0.30), 0.45, metallic=1)
    slot = material("slot", (0.01, 0.01, 0.01), 0.8)
    for sx, sy in SCREWS:
        for side in (-1, 1):
            depth = float(z[int((sy - BOTTOM) / step), int((side * sx - LEFT) / step)])
            bpy.ops.mesh.primitive_uv_sphere_add(radius=0.085, location=(center + side * sx, sy, depth))
            head = bpy.context.object
            head.scale.z = 0.45
            bpy.ops.object.shade_smooth()
            head.data.materials.append(screw)
            turn = (seed * 7 + sx * 13 + sy * 5 + side) % 3
            for quarter in (0, math.pi / 2):
                cross = box("slot", (-0.045, -0.009, -0.01), (0.045, 0.009, 0.01), slot, 0.002)
                cross.location = (center + side * sx, sy, depth + 0.036)
                cross.rotation_euler.z = turn + quarter

    # The name lies on the lower panel, which leans back.
    tilt = math.atan(-0.7)
    middle = (SLAB[0][1] + SLAB[2][1]) / 2 - 0.02
    depth = 0.62 + (-middle - HALF_H - 0.6) * 0.7 - 0.05
    edge = material("name edge", (0.16, 0.008, 0.005), 0.45)
    face = shaded("name", (0.78, 0.17, 0.01), (0.86, 0.60, 0.05), -0.32, 0.32)
    text(label, center + 0.04, middle - 0.035, depth + 0.012, 0.86, edge, "Impact.ttf", 0.32, 1.22, 0.03, tilt)
    text(label, center, middle, depth + 0.024, 0.86, face, "Impact.ttf", 0.32, 1.22, 0, tilt)

    # Below, seen on taller displays only: the holster.
    hx, hy = np.meshgrid(np.arange(-2.7, 2.7, 0.02), np.arange(-9.6, -5.3, 0.02))
    dome = 1 - (np.abs(hx) / (2.35 + 0.1 * (hy + 7.4))) ** 4 - (np.abs(hy + 7.45) / 1.95) ** 4
    hz = np.where(dome > 0, 0.1 + 1.5 * np.sqrt(np.clip(dome, 0, 1)), LIGHTS_OUT)
    hz = hz - 0.8 * cover(1 - np.hypot(hx / 0.75, (hy + 7.0) / 1.0), 0.2)
    plain = material(label + " plain", base, 0.45)
    grain(plain, 9, 0.12, 0.02)
    sheet(label + " holster", hx + center, hy, blur(hz, 2), plain)


def sign():
    """The marquee: a print lit from behind by a tube, in an aluminium frame."""
    low, high, half = 4.72, 5.66, 9.5
    step = 0.01
    x, y = np.meshgrid(np.arange(-half, half, step), np.arange(low, high, step))
    streaks = noise(x.shape, (9, 260), 5, 4) * 0.75 + noise(x.shape, (30, 420), 6, 3) * 0.5
    amount = np.clip(0.5 + 0.55 * streaks, 0, 1)[..., None]
    print_ = np.array((0.92, 0.25, 0.005)) * (1 - amount) + np.array((0.95, 0.62, 0.012)) * amount
    pale = np.clip(noise(x.shape, (14, 180), 8, 4) - 0.55, 0, 1)[..., None]
    print_ = print_ * (1 - 0.6 * pale) + np.array((1, 0.93, 0.6)) * 0.6 * pale
    # The tube is in the middle and does not reach the ends.
    lamp = 0.42 + 0.58 * np.exp(-((y - (low + high) / 2) / 0.42) ** 2)
    lamp = lamp * (0.62 + 0.38 * np.clip((half - np.abs(x)) / 2.2, 0, 1)) * (1 + 0.04 * noise(x.shape, (60, 500), 9))
    sheet("sign", x, y, np.full(x.shape, 0.55), textured("sign print", print_ * lamp[..., None], None, glow=0.27))

    halo = material("halo", (0.98, 0.88, 0.55), 0.5, glow=0.27)
    ink = material("title edge", (0.42, 0.035, 0.008), 0.5, glow=0.25)
    blue = shaded("title", (0.10, 0.30, 0.72), (0.045, 0.03, 0.36), -0.33, 0.33, glow=0.27)
    gold = shaded("numeral", (0.95, 0.50, 0.02), (0.96, 0.74, 0.08), -0.33, 0.33, glow=0.27)
    for words, at, face in (("TIME CRISIS", -0.62, blue), ("II", 2.74, gold)):
        for fatten, z, layer in ((0.15, 0.565, halo), (0.06, 0.58, ink), (0, 0.595, face)):
            text(words, at, 5.19, z, 0.9, layer, "Arial Black.ttf", 0.22, 1.12, fatten)

    metal = material("aluminium", (0.50, 0.49, 0.47), 0.48, metallic=1)
    grain(metal, 30, 0.15, 0.01)
    box("frame", (-9.62, high, 0.2), (9.62, high + 0.13, 0.78), metal)
    box("frame", (-9.62, low - 0.12, 0.2), (9.62, low, 0.78), metal)


def console():
    """Between the players: a leaning panel with a coin button for each."""
    step, lean, top, bottom, half = 0.006, 0.45, -3.5, -5.8, 1.78
    x, y = np.meshgrid(np.arange(-2.0, 2.0, step), np.arange(-6.0, -3.3, step))
    shape = x.shape
    dx = np.abs(x) - half + 0.16
    dy = np.abs(y - (top + bottom) / 2) - (top - bottom) / 2 + 0.16
    rim = 0.16 - np.hypot(np.maximum(dx, 0), np.maximum(dy, 0)) - np.minimum(np.maximum(dx, dy), 0)

    def depth(height):
        return 2.75 + (top - height) * lean

    z = depth(y) - 0.055 * cover(rim - 0.13, 0.03) - 0.09 * np.clip(1 - rim / 0.09, 0, 1) ** 2
    z = np.where(rim > 0, z, LIGHTS_OUT)
    cloud = noise(shape, (300, 300), 71)
    color = np.empty(shape + (3,))
    color[:] = (0.40, 0.385, 0.35)
    color *= (1 + 0.06 * cloud)[..., None]
    rough = 0.5 + 0.05 * cloud

    # The print: a side in each player's colour, dark, with the same streaks.
    toward = np.clip(np.abs(x) / half, 0, 1)[..., None]
    red, blue = np.array((0.34, 0.012, 0.010)), np.array((0.014, 0.030, 0.24))
    side = cover(x, 0.012)[..., None]
    print_ = (red * (1 - side) + blue * side) * (0.12 + 0.88 * toward ** 1.4)
    random = np.random.default_rng(5)
    slant = x + (y + 4.6) * 0.32
    for _ in range(34):
        at, width = random.uniform(-2.3, 2.3), random.choice([0.004, 0.007, 0.016])
        print_ = print_ + (random.uniform(0.02, 0.16) * cover(width - np.abs(slant - at), 0.008))[..., None]
    mask = cover(rim - 0.15, 0.01)
    color = color * (1 - mask[..., None]) + print_ * mask[..., None]
    # Dirt along the border and around the buttons, where hands were.
    grime = 0.6 * np.exp(-(np.abs(rim - 0.14) / 0.03) ** 2)
    for button in (-1, 1):
        away = np.hypot(x - button * BUTTON[0], y - BUTTON[1]) - BUTTON[2] - 0.12
        grime = np.maximum(grime, 0.6 * np.exp(-np.clip(away, 0, None) / 0.05))
    grime = np.clip(grime * (0.7 + 0.4 * cloud), 0, 0.8)[..., None]
    color = color * (1 - grime) + np.array((0.02, 0.016, 0.014)) * grime
    panel = textured("console", np.clip(color, 0, 1), np.clip(rough, 0.1, 1))
    grain(panel, 14, 0.10, 0.02)
    sheet("console", x, y, blur(z, 2), panel, seen=PICTURE)
    vinyl = material("pedestal", (0.022, 0.021, 0.021), 0.6)
    box("pedestal", (-1.45, -14, -1.6), (1.45, -5.2, 3.2), vinyl, 0.05)

    tilt = math.atan(-lean)
    cream = material("console text", (0.80, 0.66, 0.34), 0.5)
    cx, cy, cz = PICTURE.seen_at(0, -3.83, depth(-3.83) - 0.04)
    text("SHOOT TO ADD COINS", cx, cy, cz, 0.27, cream, "Impact.ttf", 0.0, 1.12, 0, tilt)

    collar = material("collar", (0.018, 0.018, 0.019), 0.42)
    grain(collar, 40, 0.2, 0.01)
    white = material("button text", (0.85, 0.82, 0.75), 0.5, glow=0.1)
    for button, tone, words in ((-1, (0.62, 0.012, 0.008), "1P"), (1, (0.010, 0.05, 0.55), "2P")):
        where = PICTURE.seen_at(button * BUTTON[0], BUTTON[1], depth(BUTTON[1]))
        lens = material(words + " button", tone, 0.42, glow=0.12)
        grain(lens, 20, 0.08, 0.01)

        def part(radius, thickness, lift, paint_material, bevel):
            bpy.ops.mesh.primitive_cylinder_add(vertices=96, radius=radius, depth=thickness, location=where, rotation=(tilt, 0, 0))
            made = bpy.context.object
            made.location.y -= math.sin(tilt) * lift
            made.location.z += math.cos(tilt) * lift
            made.data.materials.append(paint_material)
            rounding = made.modifiers.new("bevel", "BEVEL")
            rounding.width, rounding.segments, rounding.limit_method = bevel, 6, "ANGLE"
            bpy.ops.object.shade_smooth_by_angle(angle=math.radians(40))

        part(BUTTON[2] + 0.09, 0.14, 0.02, collar, 0.05)
        part(BUTTON[2], 0.20, 0.08, lens, 0.07)
        lift = 0.185
        text(words, where[0], where[1] - math.sin(tilt) * lift, where[2] + math.cos(tilt) * lift, 0.36, white, "Impact.ttf", 0.0, 1.1, 0, tilt)


def room():
    vinyl = material("vinyl", (0.022, 0.021, 0.021), 0.6)
    grain(vinyl, 26, 0.5, 0.03)
    box("cabinet", (-14, -14, -2.2), (14, 14, -1.55), vinyl)
    box("ledge", (-9.7, 4.35, -1.6), (9.7, 4.6, 0.3), vinyl, 0.03)
    box("divider", (-0.035, -5.1, -1.6), (0.035, 4.5, 0.75), vinyl, 0.01)
    box("top", (-9.75, 5.79, -1.6), (9.75, 14, 0.35), vinyl, 0.05)

    # An arcade by day: lamps in the ceiling, a window far to the left, and
    # the rest of the room, which is darker below.
    light("ceiling", (-3, 15, 13), (0, 0, 0), (20, 5), 2300, (1, 0.93, 0.84))
    light("window", (-24, 5, 17), (0, 0, 0), (9, 11), 2100, (0.82, 0.90, 1))
    light("bounce", (9, -13, 15), (0, -1, 0), (18, 9), 520, (1, 0.90, 0.80))
    for center in (-CENTER, CENTER):
        # The game's own light on the frame around it.
        glow = light("game", (center, 0, 0.02), (center, 0, 9), (6.6, 4.8), 26, (0.80, 0.90, 1))
        glow.visible_camera = False
    world = bpy.data.worlds.new("room")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.055, 0.056, 0.062, 1)
    bpy.context.scene.world = world


def main():
    target, percent, samples = arguments(sys.argv)
    bpy.ops.wm.read_factory_settings(use_empty=True)

    step = 0.0125 if percent > 50 else 0.02
    shell(-CENTER, (0.50, 0.014, 0.012), "PLAYER 1", 21, step)
    shell(CENTER, (0.022, 0.040, 0.27), "PLAYER 2", 57, step)
    sign()
    console()
    room()

    PICTURE.render(target, percent, samples)


main()
