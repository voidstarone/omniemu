"""Sculpting and parts shared by the DualShock 4 and DualSense models.

Both shells are pillows: a traced front outline and a slightly different back
one, closed by a front and a back height that may vary across the pad.
"""

import math

import bpy
import numpy as np
from mathutils import Matrix, Vector

from modelkit import MODEL_TO_BLENDER, at, finish
from partskit import lathe, part_tree
from sdfkit import mesh_field, polygon_distance, smooth_curve
from sonykit import DIRECTIONS, circle, key, print_text, shifted, stroke, turned

# Keeps flat words clear of the curved surface they lie on.
PRINT_LIFT = 0.012


def rounded(a, b, radius):
    """Both solids at once; unlike `intersect` the rounding radius may vary
    from point to point."""
    a, b = a + radius, b + radius
    return np.minimum(np.maximum(a, b), 0) + np.hypot(np.maximum(a, 0), np.maximum(b, 0)) - radius


def mirrored(top, right_half, bottom):
    """Closed smooth outline from its right half, traced top to bottom.
    `top` and `bottom` are the heights where it crosses the middle."""
    left_half = [(-x, y) for x, y in reversed(right_half)]
    return smooth_curve([(0, top)] + right_half + [(0, bottom)] + left_half, 6)


def flat_distance(outline, x, y):
    """Distance to an outline for a sparse grid, spread along z."""
    return polygon_distance(outline, x[..., 0], y[..., 0])[..., None]


def pillow(front_outline, back_outline, front, back, x, y, z, depth):
    """Solid between two heights whose outline changes from one trace at
    `depth[0]` to the other at `depth[1]`. `front` and `back` are pairs of
    height and edge radius."""
    blend = np.clip((depth[0] - z) / (depth[0] - depth[1]), 0, 1)
    sides = flat_distance(front_outline, x, y) * (1 - blend) + flat_distance(back_outline, x, y) * blend
    solid = rounded(sides, z - front[0], front[1])
    return rounded(solid, back[0] - z, back[1])


def rounded_box(half_width, half_height, radius, x=0.0, y=0.0, steps=6):
    """Outline of a rectangle with round corners; a pill when the radius
    reaches the smaller half."""
    points = []
    for corner, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
        for step in range(steps + 1):
            angle = math.pi / 2 * (corner + step / steps)
            points.append((
                x + sx * (half_width - radius) + radius * math.cos(angle),
                y + sy * (half_height - radius) + radius * math.sin(angle),
            ))
    return points


def rotated(points, angle):
    c, s = math.cos(angle), math.sin(angle)
    return [(x * c - y * s, x * s + y * c) for x, y in points]


def surface_hit(part, start, direction):
    """Point and outward normal where a ray meets a finished part, in model
    space."""
    offset = part.matrix_world.translation
    hit, normal, _, _ = part_tree(part).ray_cast(at(*start) - offset, at(*direction))
    if hit is None:
        raise ValueError(f"ray from {start} misses {part.name}")
    to_model = MODEL_TO_BLENDER.inverted()
    return to_model @ (hit + offset), (to_model.to_3x3() @ normal).normalized()


def print_on(part, text, name, start, direction, up, size, spec, control=False):
    """Text lying on the surface the ray hits. It moves with the part when
    the part is a control."""
    point, normal = surface_hit(part, start, direction)
    point += normal * PRINT_LIFT
    right = Vector(up).cross(normal).normalized()
    return print_text(text, name, *point, size, spec, part if control else None, right, normal.cross(right))


def lay_flat(obj, x, y, point, normal):
    """Tilts a mark drawn around (x, y) facing the player onto a surface."""
    middle = at(x, y, 0)
    turn = at(0, 0, 1).rotation_difference(at(*normal)).to_matrix().to_4x4()
    obj.matrix_world = Matrix.Translation(at(*point)) @ turn @ Matrix.Translation(-middle) @ obj.matrix_world
    return obj


def mark_on(part, points, width, x, y, closed=True):
    """Drawn line on the front surface around (x, y), facing along it."""
    point, normal = surface_hit(part, (x, y, 8), (0, 0, -1))
    return lay_flat(stroke(points, width, x, y, 0, closed), x, y, point, normal)


def filled(points, x, y, z, height=0.02):
    """Flat printed shape standing `height` proud of `z`."""
    count = len(points)
    vertices = [(px, py, h) for h in (-0.02, height) for px, py in points]
    faces = [tuple(reversed(range(count))), tuple(range(count, 2 * count))]
    faces += [(i, (i + 1) % count, count + (i + 1) % count, count + i) for i in range(count)]
    mesh = bpy.data.meshes.new("filled")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("filled", mesh)
    bpy.context.collection.objects.link(obj)
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
    return obj


def direction_key(far, near, half_width, shoulder, corner=0.16, taper=0.03):
    """Outline of the up key: a rounded square drawn to a point below."""
    w, n = half_width, half_width - taper
    points = [
        (w - corner, far), (w - 0.05, far - 0.05), (w, far - corner), (n, shoulder + 0.08), (n - 0.06, shoulder - 0.05),
        (0.1, near + 0.06), (0, near), (-0.1, near + 0.06), (-n + 0.06, shoulder - 0.05), (-n, shoulder + 0.08),
        (-w, far - corner), (-w + 0.05, far - 0.05), (-w + corner, far),
    ]
    return points


def direction_keys(shape, cx, cy, z, rise, spec, slope=0.05, edge=0.1):
    """Four separate direction keys around a point, by direction name."""
    return {
        name: key(
            shifted(turned(shape, direction), cx, cy), z, rise, f"dpad_{name}", spec, edge=edge, triangles=700,
            tilt=(slope * direction[0], slope * direction[1]),
        )
        for name, direction in DIRECTIONS.items()
    }


def concave_stick(name, x, y, rim, radius, lift, ball_spec, cap_spec):
    """Thumbstick with a dished top whose cap stands `lift` above the rim of
    its well."""
    ball = [(1.0 * math.cos(a), 0.62 * math.sin(a)) for a in (math.pi / 2 * s / 8 for s in range(8))]
    finish(lathe([(1.0, -0.3)] + ball, x, y, rim - 0.62, 40), f"ball_{name}", ball_spec)
    cap = [
        (0.5, -0.5 - lift), (0.5, -0.5), (0.62, -0.44), (0.88, -0.42), (0.97, -0.36), (1.0, -0.25), (0.995, -0.14),
        (0.96, -0.05), (0.89, 0.0), (0.81, 0.0), (0.74, -0.035), (0.67, -0.09), (0.5, -0.11), (0.02, -0.1),
    ]
    finish(lathe([(r * radius, h) for r, h in cap], x, y, rim + lift, 48), name, cap_spec)


def lever_field(profile, middle, half_width, radius):
    """Trigger drawn from the side as (z, y). `half_width` gives its inner
    and outer reach at a point of the profile."""

    def field(x, y, z):
        across = np.abs(x) - middle
        side = polygon_distance(profile, z, y)
        inner, outer = half_width(y, z)
        return rounded(side, np.maximum(-across - inner, across - outer), radius)

    return field


def build_pair(field, name, low, high, spec, cell, triangles):
    """Meshes one half of a mirrored field on each side. `low` and `high`
    bound the right-hand part."""
    parts = {}
    for side, suffix in ((-1, "left"), (1, "right")):
        reach = sorted((side * low[0], side * high[0]))
        mesh = mesh_field(field, (reach[0], *low[1:]), (reach[1], *high[1:]), cell, triangles)
        parts[suffix] = finish(mesh, f"{name}_{suffix}", spec)
    return parts


def speaker_holes(rows, pitch, radius, plate, spec):
    """Dark dots of the speaker; `rows` holds (count, y)."""
    index = 0
    for count, y in rows:
        for column in range(count):
            x = (column - (count - 1) / 2) * pitch
            point, normal = surface_hit(plate, (x, y, 8), (0, 0, -1))
            index += 1
            hole = lay_flat(filled(circle(radius, 14), x, y, 0, 0.006), x, y, point, normal)
            finish(hole, f"speaker_{index}", spec)
