"""Buttons, sticks, d-pads and printing shared by the controller models."""

import math

import bpy
import numpy as np
from mathutils import Matrix
from mathutils.bvhtree import BVHTree

from modelkit import MODEL_TO_BLENDER, at, finish
from sdfkit import intersect, mesh_field

def surface_z(parts, x, y):
    """Front surface height of the given objects at a point."""
    best = None
    for part in parts:
        origin = at(x, y, 10) - part.matrix_world.translation
        hit, _, _, _ = part_tree(part).ray_cast(origin, at(0, 0, -1))
        if hit is not None:
            z = -(hit + part.matrix_world.translation).y
            best = z if best is None else max(best, z)
    if best is None:
        raise ValueError(f"no surface under ({x}, {y})")
    return best


_trees = {}


def part_tree(part):
    if part.name not in _trees:
        bpy.context.view_layer.update()
        _trees[part.name] = BVHTree.FromObject(part, bpy.context.evaluated_depsgraph_get())
    return _trees[part.name]


def lathe(profile, x, y, z, segments=48):
    """Turns a (radius, height) profile around the axis out of the face."""
    vertices = [
        (r * math.cos(2 * math.pi * s / segments), r * math.sin(2 * math.pi * s / segments), h)
        for r, h in profile for s in range(segments)
    ]
    faces = [
        (ring * segments + s, ring * segments + (s + 1) % segments,
         (ring + 1) * segments + (s + 1) % segments, (ring + 1) * segments + s)
        for ring in range(len(profile) - 1) for s in range(segments)
    ]
    faces.append(tuple(reversed(range(segments))))
    faces.append(tuple(range((len(profile) - 1) * segments, len(profile) * segments)))
    mesh = bpy.data.meshes.new("lathe")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("lathe", mesh)
    bpy.context.collection.objects.link(obj)
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
    return obj


def button(x, y, z, radius, rise):
    """Domed button standing `rise` proud of the surface."""
    dome = [
        (radius * math.cos(a), rise * (0.45 + 0.55 * math.sin(a)))
        for a in (math.pi / 2 * step / 10 for step in range(10))
    ]
    return lathe([(radius, -0.3)] + dome + [(0.02, rise)], x, y, z)


def legend(text, x, y, z, size, parent, spec, font=None):
    """Flat printed text on a control; parented so it moves and is clicked
    with it. `font` is a path to a font file."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    if font:
        obj.data.font = bpy.data.fonts.load(font)
    obj.data.offset = 0.012
    obj.data.extrude = 0.02
    obj.data.align_x = "CENTER"
    obj.data.align_y = "CENTER"
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    corners = [v.co for v in obj.data.vertices]
    middle = [(min(c[n] for c in corners) + max(c[n] for c in corners)) / 2 for n in (0, 1)]
    obj.data.transform(Matrix.Translation((-middle[0], -middle[1], 0)))
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
    finish(obj, f"legend_{parent.name}", spec, parent)


def build_cross(cx, cy, base, reach, half_width, spec, rise=0.4, prefix="dpad"):
    """A d-pad as one rounded cross, split into four clickable arms named
    `<prefix>_up` and so on. `base` is the surface it stands on, `reach` the
    length of an arm from the centre."""

    def cross(x, y, z):
        dx, dy = np.abs(x - cx), np.abs(y - cy)
        arms = np.minimum(
            np.maximum(dx - half_width, dy - reach), np.maximum(dx - reach, dy - half_width)
        )
        # The arms dip toward the middle, where the thumb rests.
        top = base + rise * (0.68 + 0.32 * np.clip(np.hypot(dx, dy) / reach, 0, 1) ** 2)
        return intersect(intersect(arms, z - top, 0.09), base - 0.3 - z)

    def arm(turn_x, turn_y):
        def quarter(x, y, z):
            dx, dy = x - cx, y - cy
            forward, sideways = dx * turn_x + dy * turn_y, np.abs(dx * turn_y - dy * turn_x)
            return intersect(cross(x, y, z), (sideways - forward) * 0.7071 + 0.012, 0.015)
        return quarter

    margin = reach + 0.2
    low, high = (cx - margin, cy - margin, base - 0.4), (cx + margin, cy + margin, base + rise + 0.2)
    for name, turn_x, turn_y in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        finish(mesh_field(arm(turn_x, turn_y), low, high, 0.03, 2_500), f"{prefix}_{name}", spec)


def build_stick(name, x, y, rim, ball_spec, cap_spec):
    """Modern thumbstick in a well whose rim is at height `rim`."""
    ball = [(1.0 * math.cos(a), 0.72 * math.sin(a)) for a in (math.pi / 2 * s / 12 for s in range(12))]
    finish(lathe([(1.0, -0.4)] + ball, x, y, rim - 0.85), f"ball_{name}", ball_spec)
    cap = [
        (0.42, -0.5), (0.42, 0.35), (0.55, 0.5), (0.78, 0.56), (0.86, 0.63), (0.88, 0.72),
        (0.86, 0.81), (0.79, 0.87), (0.7, 0.88), (0.62, 0.84), (0.4, 0.79), (0.02, 0.77),
    ]
    finish(lathe(cap, x, y, rim), name, cap_spec)
