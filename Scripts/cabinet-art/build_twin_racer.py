"""Builds the front of two driving cabinets side by side, as a driver sees
them, and renders it with see-through screens for the player to draw behind.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_twin_racer.py \
        -- cabinet.png [percent] [samples]

Shaped after photos of an OutRun 2 twin: red mouldings at the sides, a black
hood around the screen, a yellow marquee lit from behind, and a dashboard
with a wheel and a gear stick. The lettering and the emblems are our own.
`TwinCabinetArt.twinRacer` in LibretroPlayerLib holds the same sizes.

The wheels are left out, but for their shadows, and the gear sticks stand
still: build_twin_racer_parts.py renders those, for the player to move.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cabinet_art import (  # noqa: E402
    HALF_H, HALF_W, LIGHTS_OUT, Picture, arguments, blur, box, cover, grain, light, material, noise,
    screen_distance, sheet, text, textured,
)

CENTER = 4.8  # of each screen, from the middle
PICTURE = Picture(19.2, 16.0, CENTER, view_up=-0.75)
LEFT, RIGHT, BOTTOM, TOP = -4.78, 4.78, -9.2, 3.62  # of the map of a body
DASH = -3.08  # where the dashboard starts
MARQUEE = (3.66, 4.60)
WHEEL = (0.0, -5.45)  # as seen
WHEEL_DEPTH, WHEEL_TILT = 3.55, math.radians(-24)
STICK_LEAN = math.radians(16)  # from the middle to either gear
RED = np.array((0.46, 0.010, 0.012))


def grid(step, low=BOTTOM, high=TOP):
    return np.meshgrid(np.arange(LEFT, RIGHT + step / 2, step), np.arange(low, high + step / 2, step))


def edge_of(y):
    """The outline: slimmest at the middle of the screen."""
    return 4.70 - 0.16 * np.exp(-((y + 0.4) / 2.3) ** 2)


def dash_depth(y):
    """It rises towards the driver, steeper at first."""
    down = np.clip(DASH - y, 0, None)
    return 0.42 + 0.95 * down - 0.045 * down ** 2


def heights(x, y, cell):
    ax = np.abs(x)
    # The hood: flat, black and deep around the glass.
    sides = np.clip((ax - HALF_W) / 0.34, 0, 1) * 0.42
    above = np.clip((y - HALF_H) / 0.20, 0, 1) * 0.36
    below = np.clip((-y - HALF_H) / 0.20, 0, 1) * 0.36
    body = np.maximum(np.maximum(sides, above), below)
    # The dashboard, with a padded lip.
    lip = 0.26 * np.exp(-((y - DASH + 0.10) / 0.12) ** 2)
    body = np.where(y < DASH + 0.12, np.maximum(body, dash_depth(y) + lip), body)
    # A shallow tray that the wheel and the buttons are in.
    tray = 0.30 - np.hypot(np.maximum(ax - 3.35, 0), np.maximum(np.abs(y + 6.6) - 2.55, 0))
    body -= 0.09 * cover(tray, 0.10)
    # The mouldings: broad, with a flat face that leans outwards between two
    # soft creases, standing forward and following the dashboard.
    edge = edge_of(y)
    t = np.clip((ax - (edge - 0.56)) / 0.56, 0, 1)
    face = np.minimum(np.minimum(t / 0.16, 1), 1 - np.clip((t - 0.80) / 0.20, 0, 1) ** 2 * 0.55)
    base = 0.36 + 0.75 * np.clip(DASH - y, 0, None)
    body = np.where(t > 0, np.maximum(body - 0.10, base + (0.50 + 0.16 * t) * face), body)
    body = np.where(ax > edge, LIGHTS_OUT, body)
    glass = -0.34 + 0.09 * (1 - (x / HALF_W) ** 2) * (1 - (y / HALF_H) ** 2)
    opening = screen_distance(x, y)
    body = np.where(opening > 0, np.where(opening > 0.03, glass, -0.5), body)
    return blur(body, 0.026 / cell), edge - ax, t


def paint(seed):
    step = 0.006
    x, y = grid(step)
    shape = x.shape
    height, rim, moulding = heights(x, y, step)
    cloud = noise(shape, (420, 420), seed)
    fine = noise(shape, (10, 10), seed + 2, 2)
    color = np.empty(shape + (3,))
    color[:] = (0.0125, 0.0122, 0.013)
    color *= (1 + 0.12 * cloud + 0.05 * fine)[..., None]
    rough = 0.55 + 0.05 * noise(shape, (150, 150), seed + 1) + 0.02 * fine

    def lay(cover_map, tone, roughness=None):
        nonlocal color, rough
        color = color * (1 - cover_map[..., None]) + np.asarray(tone) * cover_map[..., None]
        if roughness is not None:
            rough = rough * (1 - cover_map) + roughness * cover_map

    red = cover(moulding - 0.03, 0.025) * cover(rim, 0.02)
    lay(red, RED[None, None, :] * (1 + 0.08 * cloud)[..., None], 0.40)
    lay(red * 0.05 * np.clip((y - 1) / 3, 0, 1), (0.5, 0.45, 0.42))

    # Dirt keeps to the hollows, and what sticks out is rubbed pale.
    solid = np.where(rim > 0, height, 0)
    bend = blur(solid, 0.05 / step) - solid
    valid = cover(np.minimum(rim, -screen_distance(x, y)) - 0.10, 0.05)
    patchy = np.clip(0.55 + 0.6 * noise(shape, (80, 80), seed + 3), 0, 1)
    lay(np.clip(bend * 12, 0, 0.5) * valid * patchy, (0.020, 0.016, 0.014), 0.68)
    lay(np.clip(-bend * 7, 0, 0.16) * valid * patchy * red, (0.52, 0.20, 0.18), 0.5)
    # Dust on the dashboard, less where hands go.
    lay(0.022 * cover(DASH - y, 0.1) * (1 - red) * np.clip(0.6 + 0.5 * cloud, 0, 1), (0.42, 0.39, 0.35), 0.65)

    # Scratches, most of them low.
    random = np.random.default_rng(seed + 4)
    marks = np.zeros(shape)
    for _ in range(170):
        cx = random.uniform(-4.6, 4.6)
        cy = random.uniform(-7.5, -3.1) if random.random() < 0.65 else random.uniform(-3, 3.4)
        angle, length = random.normal(0.2, 0.7), random.exponential(0.20) + 0.04
        points = np.linspace(0, 1, max(8, int(length / step * 1.5)))
        i = ((cy + points * length * math.sin(angle) + 0.02 * np.sin(points * 3) - BOTTOM) / step).astype(int)
        j = ((cx + points * length * math.cos(angle) - LEFT) / step).astype(int)
        keep = (i > 0) & (i < shape[0] - 1) & (j > 0) & (j < shape[1] - 1)
        marks[i[keep], j[keep]] = np.maximum(marks[i[keep], j[keep]], random.uniform(0.08, 0.38) * np.sin(points[keep] * math.pi))
    marks = np.clip(blur(marks, 0.7) * 1.4, 0, 0.4) * valid
    lay(marks * red, (0.50, 0.22, 0.20), 0.6)
    lay(marks * (1 - red) * 0.6, (0.13, 0.125, 0.12), 0.6)
    lay(cover(screen_distance(x, y) + 0.02, 0.01), (0.004, 0.004, 0.005), 0.25)
    return np.clip(color, 0, 1), np.clip(rough, 0.05, 1)


def palm(x, y, at, base, size, lean=0.0):
    """How much of a palm tree covers each point."""
    px, py = (x - at) / size, (y - base) / size
    bend = lean * np.clip(py, 0, 1) ** 2
    trunk = cover(0.035 * (1.25 - 0.4 * py) - np.abs(px - bend), 0.012) * (py > 0) * (py < 1)
    tree = trunk
    for angle, length in ((-0.35, 0.62), (0.25, 0.66), (0.85, 0.55), (1.5, 0.42), (2.2, 0.55), (2.85, 0.64), (3.5, 0.62)):
        dx, dy = px - lean, py - 1
        along = dx * math.cos(angle) + dy * math.sin(angle)
        across = -dx * math.sin(angle) + dy * math.cos(angle)
        droop = 0.55 * np.clip(along, 0, None) ** 2 / length * (1 if math.cos(angle) >= 0 else -1)
        share = np.clip(along / length, 0, 1)
        tree = np.maximum(tree, cover(0.085 * np.sin(math.pi * share ** 0.7) - np.abs(across + droop), 0.012) * (along > 0) * (along < length))
    return tree


def marquee(center, seed):
    """Lit from behind by a tube: yellow, white in the middle, palms. Blank
    between those, for the player to print on."""
    low, high = MARQUEE
    half, step = 4.02, 0.008
    x, y = np.meshgrid(np.arange(-half, half, step), np.arange(low, high, step))
    shape = x.shape
    up = (y - low) / (high - low)
    white = np.exp(-(x / 1.9) ** 2 - ((up - 0.45) / 0.55) ** 2)[..., None]
    print_ = np.array((0.93, 0.60, 0.015)) * (1 - white) + np.array((0.98, 0.93, 0.62)) * white
    # A sea along the bottom, and light streaks as of speed.
    sea = (cover(0.17 - up + 0.02 * noise(shape, (12, 120), seed), 0.05) * np.clip(np.abs(x) / 1.4 - 0.4, 0, 1))[..., None]
    print_ = print_ * (1 - sea) + np.array((0.02, 0.30, 0.55)) * sea
    streaks = np.clip(noise(shape, (5, 420), seed + 1, 3) - 0.6, 0, 1)[..., None]
    print_ = print_ * (1 - 0.5 * streaks) + 0.5 * streaks * np.array((1, 0.95, 0.75))
    trees = np.zeros(shape)
    for at, size, lean in ((-3.62, 0.62, 0.12), (-3.05, 0.46, -0.10), (3.05, 0.48, 0.12), (3.60, 0.64, -0.14)):
        trees = np.maximum(trees, palm(x, y, at, low + 0.02, size, lean))
    print_ = print_ * (1 - trees[..., None]) + np.array((0.012, 0.16, 0.05)) * trees[..., None]
    lamp = (0.55 + 0.45 * np.exp(-((up - 0.5) / 0.42) ** 2)) * (0.66 + 0.34 * np.clip((half - np.abs(x)) / 1.4, 0, 1))
    lamp *= 1 + 0.04 * noise(shape, (60, 300), seed + 2)
    sheet("marquee", x + center, y, np.full(shape, 0.62), textured("marquee print", print_ * lamp[..., None], None, glow=0.26))

    # Its black frame, between red caps wider than the body.
    black = material("marquee frame", (0.018, 0.018, 0.019), 0.5)
    grain(black, 30, 0.2, 0.01)
    box("frame", (center - 4.1, low - 0.07, 0.1), (center + 4.1, low, 0.76), black)
    box("frame", (center - 4.1, high, 0.1), (center + 4.1, high + 0.07, 0.76), black)
    cap = material("cap", tuple(RED), 0.40)
    grain(cap, 9, 0.10, 0.02)
    for side in (-1, 1):
        inner, outer = sorted((center + side * 4.05, center + side * 4.72))
        box("cap", (inner, low - 0.10, 0.0), (outer, high + 0.10, 0.95), cap, 0.09)


def topper(center, seed):
    """Seen on taller displays only: a card with the coast on it."""
    low, high, half, step = 4.86, 8.0, 3.95, 0.012
    x, y = np.meshgrid(np.arange(-half, half, step), np.arange(low, high, step))
    up = np.clip((y - low) / (high - low), 0, 1)
    print_ = np.array((0.02, 0.09, 0.42)) * (1 - up[..., None]) + np.array((0.10, 0.48, 0.80)) * up[..., None]
    cloud = np.clip(noise(x.shape, (40, 130), seed, 5) - 0.35, 0, 0.8)[..., None] * (up > 0.45)[..., None]
    print_ = print_ * (1 - cloud) + np.array((0.9, 0.92, 0.95)) * cloud
    sea = (up < 0.34)[..., None] * (0.6 + 0.4 * np.clip(noise(x.shape, (4, 60), seed + 1, 3), 0, 1))[..., None]
    print_ = print_ * (1 - sea) + np.array((0.015, 0.20, 0.42)) * sea
    trees = np.maximum(palm(x, y, -2.9, low + 0.4, 1.7, 0.15), palm(x, y, 2.7, low + 0.4, 1.4, -0.18))[..., None]
    print_ = print_ * (1 - trees) + np.array((0.012, 0.10, 0.05)) * trees
    sheet("topper", x + center, y, np.full(x.shape, -0.2), textured("topper print", print_, None, glow=0.03))


def strip(center):
    """How to play, on a yellow strip above the screen."""
    low, high, half, step = 3.13, 3.47, 3.45, 0.006
    x, y = np.meshgrid(np.arange(-half, half, step), np.arange(low, high, step))
    print_ = np.empty(x.shape + (3,))
    print_[:] = (0.62, 0.42, 0.03)
    print_ *= (1 + 0.06 * noise(x.shape, (60, 200), 31))[..., None]
    for at in (-1.15, 1.15):
        line = cover(0.008 - np.abs(x - at), 0.006)[..., None]
        print_ = print_ * (1 - line) + 0.02 * line
    sheet("strip", x + center, y, np.full(x.shape, 0.40), textured("strip print", print_, np.full(x.shape, 0.5)))
    ink = material("strip text", (0.02, 0.016, 0.012), 0.5)
    for at, words in ((-2.3, "STEER TO CHOOSE"), (0, "GAS PEDAL TO SELECT"), (2.3, "LINK UP FOR 2 PLAYERS")):
        text(words, center + at, 3.30, 0.41, 0.15, ink, "Arial Bold.ttf", 0.0, 0.95)


def ring(name, major, minor, paint_material, parent, z=0.0):
    bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor, major_segments=160, minor_segments=32, location=(0, 0, z))
    return attach(name, paint_material, parent)


def disc(name, radius, thickness, paint_material, parent, x=0.0, y=0.0, z=0.0, bevel=0.03):
    bpy.ops.mesh.primitive_cylinder_add(vertices=96, radius=radius, depth=thickness, location=(x, y, z))
    made = attach(name, paint_material, parent)
    rounding = made.modifiers.new("bevel", "BEVEL")
    rounding.width, rounding.segments, rounding.limit_method = bevel, 5, "ANGLE"
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(40))
    return made


def attach(name, paint_material, parent):
    made = bpy.context.object
    made.name = name
    made.data.materials.append(paint_material)
    bpy.ops.object.shade_smooth()
    made.parent = parent
    return made


def holder(name, location, tilt):
    made = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(made)
    made.location = location
    made.rotation_euler.x = tilt
    return made


def label(words, x, y, z, size, paint_material, parent, font="Arial Bold.ttf"):
    """Text on something that is tilted."""
    before = set(bpy.data.objects)
    text(words, x, y, z, size, paint_material, font, 0.0, 1.0)
    for made in set(bpy.data.objects) - before:
        made.parent = parent


def wheel(center, number):
    """Returns what turns. The number is the player's."""
    leather = material("leather", (0.017, 0.0165, 0.017), 0.58)
    grain(leather, 55, 0.45, 0.012)
    metal = material("spokes", (0.055, 0.055, 0.058), 0.46, metallic=0.6)
    grain(metal, 40, 0.15, 0.008)
    dark = material("hub", (0.013, 0.013, 0.014), 0.5)
    steel = material("bolts", (0.42, 0.41, 0.40), 0.40, metallic=1)
    base = holder("wheel", PICTURE.seen_at(center + WHEEL[0], WHEEL[1], WHEEL_DEPTH), WHEEL_TILT)
    ring("rim", 1.80, 0.165, leather, base)
    # Thicker where the hands go.
    for side in (-1, 1):
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.21, location=(side * 1.78, 0.52, 0.0), segments=48, ring_count=24)
        grip = attach("grip", leather, base)
        grip.scale = (0.98, 2.1, 0.95)
        grip.rotation_euler.z = side * 0.29
    for angle in (math.radians(8), math.radians(172), math.radians(270)):
        bpy.ops.mesh.primitive_cube_add(size=1)
        spoke = attach("spoke", metal, base)
        # Wider at the hub.
        for vertex in spoke.data.vertices:
            wide = 0.30 if vertex.co.x < 0 else 0.17
            vertex.co = (0.40 + (vertex.co.x + 0.5) * 1.34, math.copysign(wide, vertex.co.y), vertex.co.z * 0.07)
        for at, radius in ((0.86, 0.125), (1.20, 0.100), (1.48, 0.075)):
            bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=radius, depth=1, location=(at, 0, 0))
            drill = bpy.context.object
            drill.parent = spoke
            drill.hide_render = True
            hole = spoke.modifiers.new("hole", "BOOLEAN")
            hole.object, hole.operation, hole.solver = drill, "DIFFERENCE", "EXACT"
        rounding = spoke.modifiers.new("bevel", "BEVEL")
        rounding.width, rounding.segments, rounding.limit_method = 0.018, 3, "ANGLE"
        spoke.rotation_euler.z = angle
        spoke.location.z = -0.05
        bpy.context.view_layer.objects.active = spoke
        spoke.select_set(True)
        bpy.ops.object.shade_flat()
    disc("hub", 0.60, 0.20, dark, base, z=0.02, bevel=0.06)
    disc("horn", 0.36, 0.10, material("horn", (0.60, 0.40, 0.02), 0.45), base, z=0.14, bevel=0.03)
    for i in range(6):
        angle = math.tau * (i + 0.5) / 6
        disc("bolt", 0.040, 0.05, steel, base, 0.475 * math.cos(angle), 0.475 * math.sin(angle), 0.13, 0.01)
    label(number, 0.0, 0.0, 0.196, 0.42, material("horn ink", (0.02, 0.02, 0.02), 0.5), base, "Arial Black.ttf")
    turning = [made for made in base.children_recursive if not made.hide_render]
    bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=0.40, depth=1.6, location=(0, 0, -0.9))
    attach("column", dark, base)
    return turning


def controls(center):
    """What lies on the dashboard beside the wheel. Returns the gear stick,
    which leans around its foot."""
    def on_dash(x, y, lift=0.0):
        return PICTURE.seen_at(center + x, y, float(dash_depth(np.array(y))) - 0.08 + lift)

    # Less than the dashboard's: seen from this near, it would look skewed.
    tilt = -0.30
    black = material("collar", (0.016, 0.016, 0.017), 0.5)
    ink = material("dash ink", (0.02, 0.016, 0.012), 0.5)
    pale = material("dash text", (0.62, 0.60, 0.55), 0.55)

    # The plaque at the left: what it costs and what to do.
    plaque = holder("plaque", on_dash(-2.98, -4.62, 0.22), tilt)
    yellow = material("plaque", (0.60, 0.42, 0.03), 0.48)
    grain(yellow, 20, 0.08, 0.01)
    box("plaque", (-0.52, -0.62, -0.02), (0.52, 0.62, 0.02), yellow, 0.015).parent = plaque
    for words, y, size in (("INSERT COINS", 0.38, 0.135), ("AND PRESS", 0.17, 0.105), ("START", -0.03, 0.17), ("1 COIN  1 PLAY", -0.34, 0.095)):
        label(words, 0, y, 0.026, size, ink, plaque)

    for x, y, tone, words in ((2.55, -4.05, (0.62, 0.40, 0.02), "START"), (3.18, -4.05, (0.55, 0.014, 0.010), "VIEW")):
        base = holder(words, on_dash(x, y, 0.30), tilt)
        disc("collar", 0.225, 0.10, black, base, z=0.03, bevel=0.03)
        lens = material(words, tone, 0.42, glow=0.10)
        grain(lens, 20, 0.08, 0.01)
        disc("button", 0.165, 0.16, lens, base, z=0.07, bevel=0.04)
        label(words, 0, -0.36, 0.03, 0.105, pale, base)

    # The gear stick, on a steel plate.
    base = holder("gears", on_dash(2.92, -5.55, 0.24), tilt)
    steel = material("plate", (0.30, 0.295, 0.29), 0.50, metallic=0.9)
    grain(steel, 60, 0.2, 0.006)
    box("plate", (-0.42, -0.62, -0.02), (0.42, 0.62, 0.03), steel, 0.02).parent = base
    box("slot", (-0.075, -0.42, 0.02), (0.075, 0.42, 0.04), black, 0.01).parent = base
    for words, y in (("+", 0.45), ("-", -0.47)):
        label(words, 0.24, y - 0.02, 0.036, 0.22, ink, base)
    lever = holder("lever", (0, 0.02, 0), 0)
    lever.parent = base
    chrome = material("stick", (0.42, 0.41, 0.40), 0.36, metallic=1)
    bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=0.055, depth=0.95, location=(0, 0, 0.48))
    attach("stick", chrome, lever)
    knob = material("knob", (0.016, 0.016, 0.017), 0.42)
    bpy.ops.mesh.primitive_uv_sphere_add(radius=0.215, location=(0, 0, 1.02), segments=64, ring_count=32)
    attach("knob", knob, lever)
    return lever


def cabinet(center, seed, step, number):
    """Returns its wheel's objects and its gear stick."""
    x, y = grid(step)
    z, _, _ = heights(x, y, step)
    color, rough = paint(seed)
    body = textured("body", color, rough)
    grain(body, 16, 0.14, 0.015)
    # Seen as drawn, so that the outline does not grow with the dashboard.
    sheet("body", x + center, y, z, body, seen=PICTURE)
    marquee(center, seed)
    topper(center, seed + 40)
    strip(center)
    turning = wheel(center, number)
    for made in turning:
        made.visible_camera = False
    return turning, controls(center)


def room():
    dark = material("room", (0.012, 0.012, 0.014), 0.7)
    grain(dark, 20, 0.4, 0.03)
    box("wall", (-14, -14, -2.4), (14, 14, -1.75), dark)
    light("ceiling", (-3, 15, 13), (0, 0, 0), (20, 5), 2300, (1, 0.93, 0.84))
    light("window", (-24, 5, 17), (0, 0, 0), (9, 11), 2000, (0.82, 0.90, 1))
    light("bounce", (9, -13, 15), (0, -2, 0), (18, 9), 700, (1, 0.90, 0.80))
    for center in (-CENTER, CENTER):
        # The game's own light on the hood, and on the dashboard before it.
        glow = light("game", (center, 0, 0.02), (center, -2, 9), (6.6, 4.8), 30, (0.80, 0.90, 1))
        glow.visible_camera = False
    world = bpy.data.worlds.new("room")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.055, 0.056, 0.062, 1)
    bpy.context.scene.world = world


def assemble(percent):
    """Returns what moves on each cabinet, from the left."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    step = 0.0125 if percent > 50 else 0.02
    moving = cabinet(-CENTER, 21, step, "1"), cabinet(CENTER, 57, step, "2")
    room()
    return moving


if __name__ == "__main__":
    TARGET, PERCENT, SAMPLES = arguments(sys.argv)
    assemble(PERCENT)
    PICTURE.render(TARGET, PERCENT, SAMPLES)
