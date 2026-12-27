"""Outlines, prisms and printing shared by the Nintendo controller and
handheld console models. Units are centimetres in model space."""

import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

from modelkit import MODEL_TO_BLENDER, at, bevel, finish
from partskit import surface_z
from sdfkit import polygon_distance

BOLD = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
NARROW = "/System/Library/Fonts/Supplemental/Arial Narrow Bold.ttf"
FUTURA = "/System/Library/Fonts/Supplemental/Futura.ttc"


def rounded_rect(x, y, width, height, radii, roll=0.0, steps=12):
    """Rectangle centred on (x, y). `radii` is one corner radius or four,
    counterclockwise from the top right."""
    if not isinstance(radii, (tuple, list)):
        radii = [radii] * 4
    points = []
    for corner, radius in enumerate(radii):
        sx, sy = ((1, 1), (-1, 1), (-1, -1), (1, -1))[corner]
        cx, cy = sx * (width / 2 - radius), sy * (height / 2 - radius)
        for step in range(steps + 1):
            angle = math.pi / 2 * (corner + step / steps)
            points.append((cx + radius * math.cos(angle), cy + radius * math.sin(angle)))
    c, s = math.cos(roll), math.sin(roll)
    return [(x + px * c - py * s, y + px * s + py * c) for px, py in points]


def capsule(x, y, length, width, roll=0.0):
    return rounded_rect(x, y, length, width, width / 2 - 1e-3, roll)


def bowed_rect(width, top, bottom, bow, top_radius, bottom_radius):
    """Rectangle whose lower edge sags by `bow` to `bottom` in the middle."""
    half = width / 2
    points = rounded_rect(0, top - 1, width, 2, top_radius)[:26]

    def edge(x):
        return bottom + bow * (x / half) ** 2

    inner = half - bottom_radius
    start, corner, end = (-half, edge(half) + bottom_radius), (-half, edge(half)), (-inner, edge(inner))
    left = [
        tuple((1 - t) ** 2 * a + 2 * t * (1 - t) * b + t * t * c for a, b, c in zip(start, corner, end))
        for t in np.linspace(0, 1, 13)
    ]
    middle = [(x, edge(x)) for x in np.linspace(-inner, inner, 25)[1:-1]]
    return points + left + middle + [(-x, y) for x, y in reversed(left)]


def circle(x, y, radius, steps=48):
    turn = 2 * math.pi / steps
    return [(x + radius * math.cos(turn * k), y + radius * math.sin(turn * k)) for k in range(steps)]


def aim(obj, position, normal):
    """Places an object built around +z at `position`, facing `normal`."""
    turn = Vector((0, 0, 1)).rotation_difference(Vector(normal)).to_matrix().to_4x4()
    obj.matrix_world = Matrix.Translation(at(*position)) @ MODEL_TO_BLENDER @ turn
    return obj


def prism(outline, low, high, edge=0.0, segments=3):
    """Extrudes an outline from z `low` to `high` with rounded rims. The
    origin sits in the middle, where highlighting and presses pivot."""
    cx, cy = (sum(p[n] for p in outline) / len(outline) for n in (0, 1))
    half = (high - low) / 2
    work = bmesh.new()
    rings = [[work.verts.new((x - cx, y - cy, z)) for x, y in outline] for z in (-half, half)]
    work.faces.new(rings[0])
    work.faces.new(rings[1])
    count = len(outline)
    for i in range(count):
        j = (i + 1) % count
        work.faces.new((rings[0][i], rings[0][j], rings[1][j], rings[1][i]))
    bmesh.ops.recalc_face_normals(work, faces=work.faces)
    mesh = bpy.data.meshes.new("prism")
    work.to_mesh(mesh)
    work.free()
    obj = bpy.data.objects.new("prism", mesh)
    bpy.context.collection.objects.link(obj)
    if edge:
        bevel(obj, edge, segments)
    obj.matrix_world = Matrix.Translation(at(cx, cy, low + half)) @ MODEL_TO_BLENDER
    return obj


def tube(points, radius, resolution=4):
    """Round cable through model-space points."""
    curve = bpy.data.curves.new("tube", "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = resolution
    curve.use_fill_caps = True
    spline = curve.splines.new("NURBS")
    spline.points.add(len(points) - 1)
    for point, position in zip(spline.points, points):
        point.co = (*at(*position), 1)
    spline.use_endpoint_u = True
    spline.resolution_u = 6
    obj = bpy.data.objects.new("tube", curve)
    bpy.context.collection.objects.link(obj)
    return to_mesh(obj)


def to_mesh(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    return bpy.context.object


def printing(text, x, y, z, size, spec, parent, roll=0.0, font=BOLD, normal=(0, 0, 1), spacing=1.0):
    """Flat text centred on a point of the surface, turned by `roll`."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    obj.data.font = bpy.data.fonts.load(font, check_existing=True)
    obj.data.space_character = spacing
    obj.data.resolution_u = 2
    obj.data.extrude = 0.012
    obj = to_mesh(obj)
    corners = [v.co for v in obj.data.vertices]
    middle = [(min(c[n] for c in corners) + max(c[n] for c in corners)) / 2 for n in (0, 1)]
    obj.data.transform(Matrix.Rotation(roll, 4, "Z") @ Matrix.Translation((-middle[0], -middle[1], 0)))
    aim(obj, (x, y, z), normal)
    return finish(obj, f"legend_{parent.name}", spec, parent)


def segment_distance(x, y, start, end):
    """Distance in the face plane to a line segment, for slots and grooves."""
    (ax, ay), (bx, by) = start, end
    ex, ey = bx - ax, by - ay
    along = np.clip(((x - ax) * ex + (y - ay) * ey) / (ex * ex + ey * ey), 0, 1)
    return np.hypot(x - ax - along * ex, y - ay - along * ey)


def even_shading(obj):
    """Weights normals by face area, so flat faces stay flat between the
    long triangles that decimation leaves."""
    obj.modifiers.new("normals", "WEIGHTED_NORMAL").keep_sharp = True
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier="normals")
    return obj


def cross_outline(cx, cy, reach, half):
    """The twelve corners of a d-pad, counterclockwise."""
    corner = [(half, reach), (-half, reach), (-half, half), (-reach, half), (-reach, -half), (-half, -half)]
    return [(cx + x, cy + y) for x, y in corner + [(-x, -y) for x, y in corner]]


def triangle(x, y, size, direction):
    """Arrowhead pointing along the unit vector `direction`."""
    dx, dy = direction
    return [
        (x + dx * size, y + dy * size),
        (x - dx * size * 0.6 - dy * size, y - dy * size * 0.6 + dx * size),
        (x - dx * size * 0.6 + dy * size, y - dy * size * 0.6 - dx * size),
    ]


def pockets(x, y, z, outlines, floor, gap=0.05):
    """Field of the holes that controls sit in, down to z `floor`."""
    holes = [polygon_distance(outline, x[..., 0], y[..., 0]) for outline in outlines]
    return np.maximum(np.minimum.reduce(holes)[..., None] - gap, floor - z)


def slots(x, y, z, lines, width, floor):
    """Field of round-ended grooves along `lines`, down to z `floor`."""
    nearest = np.minimum.reduce([segment_distance(x, y, *line) for line in lines])
    return np.maximum(nearest - width / 2, floor - z)


def decal(outline, parent, spec, lift=0.012):
    """Printed shape lying on `parent`."""
    cx, cy = (sum(p[n] for p in outline) / len(outline) for n in (0, 1))
    z = surface_z([parent], cx, cy)
    return finish(prism(outline, z - 0.04, z + lift), f"legend_{parent.name}", spec, parent)


def label(text, x, y, size, parent, spec, **style):
    """Text printed on the front of `parent`."""
    return printing(text, x, y, surface_z([parent], x, y) + 0.002, size, spec, parent, **style)


def dpad_arrows(cx, cy, distance, size, spec):
    """Arrowheads on the arms that build_cross made."""
    for name, dx, dy in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        arm = bpy.data.objects[f"dpad_{name}"]
        decal(triangle(cx + dx * distance, cy + dy * distance, size, (dx, dy)), arm, spec)
