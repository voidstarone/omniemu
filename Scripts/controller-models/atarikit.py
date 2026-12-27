"""Shapes shared by the Atari controller models."""

import math

import bpy
import numpy as np
from mathutils import Matrix, Vector

from modelkit import MODEL_TO_BLENDER, at, bevel, disc, finish, join
from sdfkit import mesh_field

ROUNDED_FONT = "/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf"
SANS_FONT = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"

BLACK = ("black", (0.024, 0.024, 0.026), 0.62)
GLOSS_BLACK = ("gloss_black", (0.012, 0.012, 0.014), 0.24)
RUBBER = ("rubber", (0.018, 0.018, 0.02), 0.5)
ALUMINUM = ("aluminum", (0.6, 0.61, 0.62), 0.35)
SCREW = ("screw", (0.006, 0.006, 0.007), 0.6)
RAINBOW = [
    ("stripe_orange", (0.9, 0.35, 0.03), 0.4),
    ("stripe_red", (0.7, 0.05, 0.03), 0.4),
    ("stripe_purple", (0.2, 0.05, 0.25), 0.4),
    ("stripe_blue", (0.03, 0.12, 0.55), 0.4),
    ("stripe_green", (0.1, 0.5, 0.08), 0.4),
]


def place(obj, x, y, z, tilt=0.0, roll=0.0, lean=0.0):
    """Puts a model-space mesh at a point. `tilt` leans its face toward the
    top edge (rotation about x), `lean` toward the right (about y), and
    `roll` turns it on the face."""
    obj.matrix_world = (
        Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
        @ Matrix.Rotation(lean, 4, "Y") @ Matrix.Rotation(tilt, 4, "X") @ Matrix.Rotation(roll, 4, "Z")
    )
    return obj


def box(x, y, z, size, edge, tilt=0.0, roll=0.0, segments=2):
    """Bevelled box centred on a point, lying on a tilted face."""
    bpy.ops.mesh.primitive_cube_add(size=1)
    obj = bpy.context.object
    obj.data.transform(Matrix.Diagonal((*size, 1)))
    bevel(obj, edge, segments)
    return place(obj, x, y, z, tilt, roll)


def loft(sections, x, y, z, tilt=0.0, roll=0.0):
    """Skins (outline, height) sections, all with the same point count, given
    counter-clockwise from the bottom up."""
    count = len(sections[0][0])
    vertices = [(u, v, height) for outline, height in sections for u, v in outline]
    faces = [
        (ring * count + n, ring * count + (n + 1) % count,
         (ring + 1) * count + (n + 1) % count, (ring + 1) * count + n)
        for ring in range(len(sections) - 1) for n in range(count)
    ]
    faces.append(tuple(reversed(range(count))))
    faces.append(tuple(range((len(sections) - 1) * count, len(sections) * count)))
    mesh = bpy.data.meshes.new("loft")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("loft", mesh)
    bpy.context.collection.objects.link(obj)
    return place(obj, x, y, z, tilt, roll)


def printed(text, x, y, z, size, name, spec, parent=None, font=SANS_FONT, tilt=0.0, roll=0.0,
            lean=0.0, stretch=1.0):
    """Text lying on a face that may be tilted or turned; `z` is the height of
    the surface at its centre."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    obj.data.font = bpy.data.fonts.load(font, check_existing=True)
    obj.data.resolution_u = 3
    obj.data.extrude = 0.012
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    corners = [v.co for v in obj.data.vertices]
    middle = [(min(c[n] for c in corners) + max(c[n] for c in corners)) / 2 for n in (0, 1)]
    obj.data.transform(Matrix.Diagonal((stretch, 1, 1, 1)) @ Matrix.Translation((-middle[0], -middle[1], 0)))
    return finish(place(obj, x, y, z, tilt, roll, lean), name, spec, parent)


def rainbow(name, start, end, width, z_of, tilt=0.0):
    """Coloured strip between two points of a face, first colour at `start`."""
    start, end = np.array(start), np.array(end)
    step = (end - start) / len(RAINBOW)
    roll = math.atan2(step[1], step[0])
    for index, spec in enumerate(RAINBOW):
        x, y = start + step * (index + 0.5)
        size = (float(np.hypot(*step)), width, 0.03)
        finish(box(x, y, z_of(y), size, 0.004, tilt, roll, 1), f"{name}_{index}", spec)


def cable_stub(x, y, z, radius, length):
    """Ribbed strain relief and the start of the cable, leaving the top edge."""
    up = Vector((0, 1, 0))
    pieces = [disc(x, y + length * 0.75, z, radius * 0.55, length * 1.5, 0.03, up, 24)]
    ribs = 5
    for rib in range(ribs):
        shrink = 1 - 0.3 * rib / ribs
        offset = length * (rib + 0.5) / ribs
        pieces.append(disc(x, y + offset, z, radius * shrink, length / ribs * 0.68, 0.04, up, 24))
    return finish(join(pieces), "cable", RUBBER)


def mesh_sloped(field, y0, z0, slope, low, high, cell, triangles):
    """Meshes a field on a grid that follows a face sloping up toward the top
    edge through (y0, z0), so that its edges come out straight. `low` and
    `high` are the box in the sloped frame."""
    tilt = math.atan(slope)

    def turned(x, v, w):
        y = y0 + v * math.cos(tilt) - w * math.sin(tilt)
        z = z0 + v * math.sin(tilt) + w * math.cos(tilt)
        return field(x, y, z)

    return place(mesh_field(turned, low, high, cell, triangles), 0, y0, z0, tilt)


def rounded_rect(u, v, half_u, half_v, radius):
    """Signed distance to a rounded rectangle centred on the origin."""
    du, dv = np.abs(u) - half_u + radius, np.abs(v) - half_v + radius
    return np.hypot(np.maximum(du, 0), np.maximum(dv, 0)) + np.minimum(np.maximum(du, dv), 0) - radius


def line(value, start, end):
    """Height at `value` of the straight line through two (position, height)
    points."""
    (a, height_a), (b, height_b) = start, end
    return height_a + (value - a) * (height_b - height_a) / (b - a)
