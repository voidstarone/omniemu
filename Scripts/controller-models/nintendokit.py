"""Tracing, plates, caps and printing shared by the Nintendo controller models.

Outlines are lists of (x, y) points in centimetres.
"""

import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

from modelkit import MODEL_TO_BLENDER, apply_modifiers, at, finish
from partskit import lathe, part_tree
from sdfkit import intersect

RIGHT, UP, BACK, FRONT = (1, 0, 0), (0, 1, 0), (0, 0, -1), (0, 0, 1)
LEFT = (-1, 0, 0)
FONTS = "/System/Library/Fonts/Supplemental"
CONDENSED = f"{FONTS}/DIN Condensed Bold.ttf"
# How far printing stands off the surface, enough to win the depth test.
PRINT_LIFT = 0.012


def srgb(code):
    """Linear colour for a "#rrggbb" sampled from a photo."""
    channels = (int(code[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels)


class Photo:
    """Turns pixels of a straight-on reference photo into centimetres."""

    def __init__(self, origin, pixels_per_cm):
        self.origin = origin
        self.scale = pixels_per_cm

    def point(self, x, y):
        return ((x - self.origin[0]) / self.scale, (self.origin[1] - y) / self.scale)

    def points(self, pixels):
        return [self.point(x, y) for x, y in pixels]

    def length(self, pixels):
        return pixels / self.scale


# Outlines

def arc(cx, cy, radius, start, end, steps=10):
    angles = (math.radians(start + (end - start) * step / steps) for step in range(steps + 1))
    return [(cx + radius * math.cos(a), cy + radius * math.sin(a)) for a in angles]


def circle(cx, cy, radius, steps=64):
    return arc(cx, cy, radius, 0, 360, steps)[:-1]


def rounded_box(left, bottom, right, top, radius, bottom_radius=None):
    """Upright rectangle; `bottom_radius` overrides the lower two corners."""
    low = radius if bottom_radius is None else bottom_radius
    result = []
    for cx, cy, r, start in (
        (right - radius, top - radius, radius, 0), (left + radius, top - radius, radius, 90),
        (left + low, bottom + low, low, 180), (right - low, bottom + low, low, 270),
    ):
        result += arc(cx, cy, r, start, start + 90, 6) if r else [(cx, cy)]
    return result


def stadium(ax, ay, bx, by, radius):
    """Rectangle with round ends whose centres are a and b."""
    turn = math.degrees(math.atan2(by - ay, bx - ax))
    return arc(bx, by, radius, turn - 90, turn + 90, 16) + arc(ax, ay, radius, turn + 90, turn + 270, 16)


def cross(cx, cy, reach, half_width, radius):
    """Plus shape with rounded outer corners."""
    arm = arc(reach - radius, half_width - radius, radius, 0, 90, 5) + [(half_width, half_width)]
    arm = [(reach, -half_width + radius)] + arm
    result = []
    for turn in range(4):
        c, s = ((1, 0), (0, 1), (-1, 0), (0, -1))[turn]
        for x, y in arc(reach - radius, -half_width + radius, radius, -90, 0, 5)[:-1] + arm:
            result.append((cx + x * c - y * s, cy + x * s + y * c))
    return result


def strokes(polyline, width, closed=False):
    """One rectangle per segment of a line drawn `width` wide."""
    ends = polyline[1:] + polyline[:1] if closed else polyline[1:]
    result = []
    for (ax, ay), (bx, by) in zip(polyline, ends):
        length = math.hypot(bx - ax, by - ay)
        ux, uy = (bx - ax) / length * width / 2, (by - ay) / length * width / 2
        ax, ay, bx, by = ax - ux, ay - uy, bx + ux, by + uy
        result.append([(ax + uy, ay - ux), (bx + uy, by - ux), (bx - uy, by + ux), (ax - uy, ay + ux)])
    return result


# Solids

def plate(outlines, back, front, edge, segments=3):
    """Solid between two depths from an outline, any further ones being
    holes. The rims are rounded to `edge`."""
    curve = bpy.data.curves.new("plate", "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    solid = np.array(outlines[0])
    cx, cy = (solid.min(axis=0) + solid.max(axis=0)) / 2
    for outline in outlines:
        spline = curve.splines.new("POLY")
        spline.points.add(len(outline) - 1)
        for point, (x, y) in zip(spline.points, outline):
            point.co = (x - cx, y - cy, 0, 1)
        spline.use_cyclic_u = True
    curve.extrude = (front - back) / 2 - edge
    curve.bevel_depth = edge
    curve.bevel_resolution = segments
    curve.offset = -edge
    obj = bpy.data.objects.new("plate", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    obj.matrix_world = Matrix.Translation(at(cx, cy, (back + front) / 2)) @ MODEL_TO_BLENDER
    return obj


def cap(x, y, z, radius, rise, crown=0.0, edge=0.07, depth=0.4):
    """Round button cap with a rounded rim at height `rise`; `crown` lifts
    its middle, or hollows it when negative."""
    rim = [
        (radius - edge * (1 - math.cos(a)), rise - edge * (1 - math.sin(a)))
        for a in (math.pi / 2 * step / 4 for step in range(5))
    ]
    inner = radius - edge
    top = [(inner * s, rise + crown * (1 - s * s)) for s in (0.75, 0.45, 0.02)]
    return lathe([(radius, -depth)] + rim + top, x, y, z)


def cable(x, y, z, radius, length, lean=0.0):
    """Stub of the lead leaving the top edge."""
    rings = [
        (cx, cy) for cx, cy in ((x + lean * t * t, y + length * t) for t in (step / 8 for step in range(9)))
    ]
    segments = 24
    vertices = [
        at(cx + radius * math.cos(a), cy, z + radius * math.sin(a))
        for cx, cy in rings for a in (2 * math.pi * s / segments for s in range(segments))
    ]
    faces = [
        (r * segments + s, (r + 1) * segments + s,
         (r + 1) * segments + (s + 1) % segments, r * segments + (s + 1) % segments)
        for r in range(len(rings) - 1) for s in range(segments)
    ]
    faces.append(tuple(range(segments)))
    faces.append(tuple(reversed(range((len(rings) - 1) * segments, len(rings) * segments))))
    mesh = bpy.data.meshes.new("cable")
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new("cable", mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def even_shading(obj):
    """Lets big faces decide the shading at their corners, so flat areas of
    a sculpted shell stay evenly lit up to their rounded edges."""
    modifier = obj.modifiers.new("weighted", "WEIGHTED_NORMAL")
    modifier.keep_sharp = True
    apply_modifiers(obj)
    return obj


# Fields

def flat(distance, x, y):
    """Evaluates a field that ignores z once for the whole grid."""
    return distance(x[..., 0], y[..., 0])[..., None]


def hermite(known, values, wanted):
    """Smooth curve through uneven samples."""
    slopes = np.gradient(values, known)
    index = np.clip(np.searchsorted(known, wanted, "right") - 1, 0, len(known) - 2)
    span = known[index + 1] - known[index]
    t = (wanted - known[index]) / span
    return (
        values[index] * (2 * t**3 - 3 * t**2 + 1) + values[index + 1] * (3 * t**2 - 2 * t**3)
        + slopes[index] * span * (t**3 - 2 * t**2 + t) + slopes[index + 1] * span * (t**3 - t**2)
    )


def loft(rows, x, y, z, power=2.3):
    """Organic limb along y. Each row, bottom first, is (y, centre x, half
    width, centre z, half depth) of a rounded cross-section."""
    heights, *columns = np.array(rows, float).T
    dense = np.linspace(heights[0], heights[-1], 241)
    cx, half_x, cz, half_z = (np.interp(y, dense, hermite(heights, column, dense)) for column in columns)
    across, deep = np.abs(x - cx) / half_x, np.abs(z - cz) / half_z
    section = ((across**power + deep**power) ** (1 / power) - 1) * np.minimum(half_x, half_z)
    return intersect(section, np.maximum(heights[0] - y, y - heights[-1]), 0.3)


def octagon_distance(x, y, radius):
    """Stick gate with corners `radius` away, one of them straight up."""
    angles = (math.radians(22.5 + 45 * k) for k in range(8))
    sides = [x * math.cos(a) + y * math.sin(a) for a in angles]
    return np.maximum.reduce(sides) - radius * math.cos(math.radians(22.5))


def blend(a, b, radius):
    """Union of two solids with the crease between them filled."""
    mix = np.clip(0.5 + 0.5 * (b - a) / radius, 0, 1)
    return b + (a - b) * mix - radius * mix * (1 - mix)


# Printing

def shapes(outlines):
    """Flat sheet of separate shapes, for `stamp`."""
    vertices = [(x, y, 0) for outline in outlines for x, y in outline]
    faces, start = [], 0
    for outline in outlines:
        faces.append(tuple(range(start, start + len(outline))))
        start += len(outline)
    mesh = bpy.data.meshes.new("shapes")
    mesh.from_pydata(vertices, [], faces)
    return mesh


def lettering(text, width, height, font=CONDENSED, slant=0.0):
    """Flat sheet of text fitted to a box around its origin, for `stamp`."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.font = bpy.data.fonts.load(font, check_existing=True)
    bpy.ops.object.convert(target="MESH")
    mesh = bpy.context.object.data
    bpy.data.objects.remove(bpy.context.object)
    corners = np.array([v.co[:2] for v in mesh.vertices])
    low, high = corners.min(axis=0), corners.max(axis=0)
    fit = Matrix.Diagonal((width / (high[0] - low[0]), height / (high[1] - low[1]), 1, 1))
    mesh.transform(fit @ Matrix.Translation((*(-(low + high) / 2), 0)))
    mesh.transform(Matrix(((1, slant, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1))))
    return mesh


def stamp(sheet, name, spec, parent, origin, right=RIGHT, up=UP, onto=None):
    """Prints a flat sheet on the surface of `parent`, or of the parts in
    `onto`, projecting it along its own normal so it follows the relief."""
    right, up = Vector(right).normalized(), Vector(up).normalized()
    normal = right.cross(up)
    work = bmesh.new()
    work.from_mesh(sheet)
    bmesh.ops.triangulate(work, faces=work.faces)
    for _ in range(3):
        long_edges = [e for e in work.edges if e.calc_length() > 0.25]
        if long_edges:
            bmesh.ops.subdivide_edges(work, edges=long_edges, cuts=1)
            bmesh.ops.triangulate(work, faces=work.faces)
    parts = onto or [parent]
    start = Vector(origin)
    down = at(*-normal)
    for vertex in work.verts:
        source = at(*(start + right * vertex.co.x + up * vertex.co.y + normal * 8))
        hits = []
        for part in parts:
            offset = part.matrix_world.translation
            hit = part_tree(part).ray_cast(source - offset, down)[0]
            if hit is not None:
                hits.append(hit + offset)
        if not hits:
            raise ValueError(f"{name} hangs over the edge of {parent.name}")
        vertex.co = min(hits, key=lambda hit: (hit - source).length) - down * PRINT_LIFT
    mesh = bpy.data.meshes.new(name)
    work.to_mesh(mesh)
    work.free()
    centre = sum((v.co for v in mesh.vertices), Vector()) / len(mesh.vertices)
    mesh.transform(Matrix.Translation(-centre))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.matrix_world = Matrix.Translation(centre)
    return finish(obj, name, spec, parent)


def screw_holes(points, radius, spec, back_part):
    """Dark spots where the screws sink into the back."""
    spots = [circle(-x, y, radius, 24) for x, y in points]
    return stamp(shapes(spots), "screws", spec, back_part, (0, 0, 0), right=LEFT)


def label_control(text, control, spec, origin, width, height, right=RIGHT, up=UP, **style):
    """Text on a control, moving and clicking with it."""
    sheet = lettering(text, width, height, **style)
    return stamp(sheet, f"legend_{control.name}", spec, control, origin, right, up)


def dpad_arrows(cx, cy, distance, size, spec):
    """Triangles on the four arms made by `build_cross`."""
    for name, dx, dy in (("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)):
        tip = (dx * size * 0.55, dy * size * 0.55)
        base = (-dx * size * 0.45, -dy * size * 0.45)
        side = (dy * size * 0.52, -dx * size * 0.52)
        triangle = [tip, (base[0] - side[0], base[1] - side[1]), (base[0] + side[0], base[1] + side[1])]
        control = bpy.data.objects[f"dpad_{name}"]
        origin = (cx + dx * distance, cy + dy * distance, 0)
        stamp(shapes([triangle]), f"legend_dpad_{name}", spec, control, origin)
