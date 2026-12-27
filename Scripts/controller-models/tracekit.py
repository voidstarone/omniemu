"""Building blocks for controllers traced from a straight-on photo.

`Trace` turns photo pixels into centimetres. The outline helpers return closed
polygons, which serve both as flat plates (`plate`) and as regions of a signed
distance field (`region`).
"""

import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix

from modelkit import MODEL_TO_BLENDER, apply_modifiers, at, finish
from partskit import surface_z
from sdfkit import intersect, mesh_field, polygon_distance, smoothstep


class Trace:
    """Maps a photo's pixels to model centimetres around an origin pixel."""

    def __init__(self, origin, pixels_per_cm):
        self.origin = origin
        self.scale = pixels_per_cm

    def __call__(self, x, y):
        return ((x - self.origin[0]) / self.scale, (self.origin[1] - y) / self.scale)

    def length(self, pixels):
        return pixels / self.scale

    def outline(self, points):
        return [self(*point) for point in points]


def arc(cx, cy, radius, start, end, steps=16):
    """Points along a circle; degrees, 0 to the right, 90 toward +y."""
    angles = np.radians(np.linspace(start, end, steps + 1))
    return [(cx + radius * math.cos(a), cy + radius * math.sin(a)) for a in angles]


def rounded(points, radius, steps=6):
    """Polygon with its corners rounded; `radius` is one value or one for
    each corner."""
    radii = [radius] * len(points) if np.isscalar(radius) else radius
    result = []
    for index, (corner, r) in enumerate(zip(np.asarray(points, float), radii)):
        before = np.asarray(points[index - 1], float) - corner
        after = np.asarray(points[(index + 1) % len(points)], float) - corner
        reach = min(r, np.hypot(*before) * 0.5, np.hypot(*after) * 0.5)
        if reach == 0:
            result.append(tuple(corner))
            continue
        start = corner + before / np.hypot(*before) * reach
        end = corner + after / np.hypot(*after) * reach
        result += bend(start, corner, end, steps)
    return result


def bend(start, corner, end, steps=6):
    """Points of a rounded corner between two walls."""
    start, corner, end = (np.asarray(p, float) for p in (start, corner, end))
    return [
        tuple((1 - t) ** 2 * start + 2 * t * (1 - t) * corner + t * t * end)
        for t in np.linspace(0, 1, steps + 1)
    ]


def box(cx, cy, half_width, half_height, radius=0.0):
    """Upright rectangle, rounded with true circular corners."""
    w, h = half_width - radius, half_height - radius
    if radius == 0:
        return [(cx - w, cy - h), (cx + w, cy - h), (cx + w, cy + h), (cx - w, cy + h)]
    corners = ((w, h, 0), (-w, h, 90), (-w, -h, 180), (w, -h, 270))
    return [p for dx, dy, a in corners for p in arc(cx + dx, cy + dy, radius, a, a + 90, 8)]


def region(outline, x, y):
    """Distance to a polygon's walls, for fields evaluated on sparse grids."""
    return polygon_distance(np.asarray(outline), x[..., 0], y[..., 0])[..., None]


def plate(outlines, z, thickness, edge=0.0):
    """Flat plate whose face is at height `z`. The first outline is solid,
    the rest are holes."""
    curve = bpy.data.curves.new("plate", "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    for outline in outlines:
        spline = curve.splines.new("POLY")
        spline.points.add(len(outline) - 1)
        for point, (x, y) in zip(spline.points, outline):
            point.co = (x, y, 0, 1)
        spline.use_cyclic_u = True
    curve.extrude = thickness / 2 - edge
    curve.bevel_depth = edge
    curve.bevel_resolution = 2
    curve.offset = -edge
    obj = bpy.data.objects.new("plate", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    # The outlines are absolute, so the origin moves to the first one's middle.
    middle = np.mean([np.min(outlines[0], axis=0), np.max(outlines[0], axis=0)], axis=0)
    obj.data.transform(Matrix.Translation((-middle[0], -middle[1], 0)))
    obj.matrix_world = Matrix.Translation(at(*middle, z - thickness / 2)) @ MODEL_TO_BLENDER
    return obj


def clean(obj, angle=1.5):
    """Merges faces that lie in one plane, which sculpted flats are full of."""
    modifier = obj.modifiers.new("planar", "DECIMATE")
    modifier.decimate_type = "DISSOLVE"
    modifier.angle_limit = math.radians(angle)
    apply_modifiers(obj)
    return obj


def settle(obj):
    """Lets large faces decide the shading, so reduced meshes stay smooth.
    Call it on a finished part."""
    modifier = obj.modifiers.new("normals", "WEIGHTED_NORMAL")
    modifier.keep_sharp = True
    apply_modifiers(obj)
    return obj


def recenter(obj):
    """Moves the origin to the middle, where highlighting and presses pivot."""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
    return obj


def print_on(text, x, y, size, body, spec, font=None, weight=0.0, lift=0.012):
    """Prints text on a body part at whatever height its surface has there.
    `weight` thickens the strokes."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    if font:
        obj.data.font = bpy.data.fonts.load(font, check_existing=True)
    obj.data.offset = weight
    obj.data.extrude = 0.015
    obj.data.resolution_u = 4
    obj.data.align_x = "CENTER"
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    corners = np.array([v.co[:2] for v in obj.data.vertices])
    middle = (corners.min(axis=0) + corners.max(axis=0)) / 2
    obj.data.transform(Matrix.Translation((-middle[0], -middle[1], 0)))
    z = surface_z([body], x, y) + lift - 0.015
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
    return finish(obj, f"print_{text.lower()}", spec, body)


def build_disc_pad(cx, cy, base, radius, half_width, spec, rise=0.36, relief=0.14, dimple=0.27):
    """A round d-pad with a cross standing `relief` above its disc, split
    into four clickable quarters."""

    def pad(x, y, z):
        dx, dy = x - cx, y - cy
        distance = np.hypot(dx, dy)
        across = np.minimum(np.abs(dx), np.abs(dy))
        cross = 1 - smoothstep(half_width - 0.05, half_width + 0.07, across)
        top = base + rise - relief + relief * cross
        top = top - 0.12 * (1 - np.clip(distance / dimple, 0, 1) ** 2)
        return intersect(intersect(distance - radius, z - top, 0.07), base - 0.3 - z)

    build_quarters(pad, cx, cy, radius + 0.1, base - 0.35, base + rise + 0.1, spec)


def build_quarters(pad, cx, cy, margin, bottom, top, spec):
    """Meshes the field of a one-piece round d-pad and splits it along its
    diagonals into `dpad_up` and so on."""
    whole = mesh_field(pad, (cx - margin, cy - margin, bottom), (cx + margin, cy + margin, top), 0.03, 9_000)
    diagonals = {"up": (1, 1, -1, 1), "down": (1, -1, -1, -1), "left": (-1, 1, -1, -1), "right": (1, 1, 1, -1)}
    for name, (ax, ay, bx, by) in diagonals.items():
        quarter = duplicate(whole)
        for nx, ny in ((ax, ay), (bx, by)):
            slice_off(quarter, (cx, cy, 0), (nx, ny, 0))
        settle(finish(recenter(quarter), f"dpad_{name}", spec))
    bpy.data.objects.remove(whole)


def duplicate(obj):
    copy = obj.copy()
    copy.data = obj.data.copy()
    bpy.context.collection.objects.link(copy)
    return copy


def split(obj, point, normal, gap):
    """Cuts a sculpted part in two along a plane, leaving a clean seam.
    Returns the piece the normal points to, then the other."""
    normal = np.asarray(normal, float) / np.linalg.norm(normal)
    ahead, behind = obj, duplicate(obj)
    slice_off(ahead, np.asarray(point) + normal * gap / 2, normal)
    slice_off(behind, np.asarray(point) - normal * gap / 2, -normal)
    return ahead, behind


def slice_off(obj, point, normal):
    """Cuts away the side of a plane its normal points away from and closes
    the cut, in the object's own coordinates."""
    work = bmesh.new()
    work.from_mesh(obj.data)
    cut = bmesh.ops.bisect_plane(
        work, geom=work.verts[:] + work.edges[:] + work.faces[:],
        plane_co=point, plane_no=normal, clear_inner=True,
    )["geom_cut"]
    bmesh.ops.holes_fill(work, edges=[e for e in cut if isinstance(e, bmesh.types.BMEdge)])
    work.to_mesh(obj.data)
    work.free()
