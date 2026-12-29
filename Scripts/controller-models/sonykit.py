"""Printing, symbols and controls shared by OmniEmu's PlayStation models.

Everything here works in model space, in centimetres. Symbols are drawn as
thin raised strokes so they read as print and stay flat on their button.
"""

import math

import bpy
import numpy as np
from mathutils import Matrix, Vector

from modelkit import MODEL_TO_BLENDER, apply_modifiers, at, finish
from partskit import lathe
from sdfkit import intersect, mesh_field, polygon_distance, smooth_curve

FONT = "/System/Library/Fonts/Supplemental/Arial.ttf"
PRINT_DEPTH = 0.015

FACE_SYMBOLS = {
    "button_triangle": (0, 1, "legend_green", (0.03, 0.62, 0.42)),
    "button_circle": (1, 0, "legend_red", (0.85, 0.06, 0.045)),
    "button_cross": (0, -1, "legend_blue", (0.2, 0.38, 0.9)),
    "button_square": (-1, 0, "legend_pink", (0.78, 0.24, 0.62)),
}
DIRECTIONS = {"up": (0, 1), "down": (0, -1), "left": (-1, 0), "right": (1, 0)}


def smooth_union(a, b, radius):
    """Two solids melted together with a fillet of about `radius`."""
    h = np.clip(0.5 + 0.5 * (b - a) / radius, 0, 1)
    return b + (a - b) * h - radius * h * (1 - h)


def flatten_shading(obj):
    """Lets the large faces set the normals, so flat panels shade evenly
    right up to their rounded edges."""
    modifier = obj.modifiers.new("shading", "WEIGHTED_NORMAL")
    modifier.keep_sharp = True
    apply_modifiers(obj)


def open_curve(points, steps=8):
    """Smooth curve through the points that keeps its two ends."""
    points = np.asarray(points, float)
    padded = np.vstack([2 * points[0] - points[1], points, 2 * points[-1] - points[-2]])
    return smooth_curve(padded, steps)[steps:len(points) * steps + 1].tolist()


def turned(points, direction):
    """Points drawn for `up`, turned to face another direction."""
    dx, dy = direction
    return [(x * dy + y * dx, y * dy - x * dx) for x, y in points]


def shifted(points, x, y):
    return [(px + x, py + y) for px, py in points]


def circle(radius, segments=40):
    return [
        (radius * math.cos(2 * math.pi * s / segments), radius * math.sin(2 * math.pi * s / segments))
        for s in range(segments)
    ]


def _solid(vertices, faces, name):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def stroke(points, width, x, y, z, closed=True):
    """Flat line of `width` through the points with mitred corners, its
    underside sunk a little below `z`."""
    points = [Vector(p) for p in points]
    count = len(points)
    vertices = []
    for index, point in enumerate(points):
        before = points[index - 1] if closed or index else None
        after = points[(index + 1) % count] if closed or index < count - 1 else None
        incoming = (point - before).normalized() if before else (after - point).normalized()
        outgoing = (after - point).normalized() if after else incoming
        normal = Vector((-(incoming + outgoing).y, (incoming + outgoing).x)).normalized()
        reach = width / 2 / max(normal.dot(Vector((-incoming.y, incoming.x))), 0.3)
        for side in (-1, 1):
            for height in (-PRINT_DEPTH, PRINT_DEPTH):
                corner = point + normal * reach * side
                vertices.append((corner.x, corner.y, height))
    faces = []
    for index in range(count if closed else count - 1):
        a, b = index * 4, (index + 1) % count * 4
        faces += [(a, b, b + 2, a + 2), (a + 1, a + 3, b + 3, b + 1), (a, a + 1, b + 1, b), (a + 2, b + 2, b + 3, a + 3)]
    if not closed:
        end = (count - 1) * 4
        faces += [(0, 2, 3, 1), (end, end + 1, end + 3, end + 2)]
    obj = _solid(vertices, faces, "stroke")
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER
    return obj


def dots(centers, radius, z):
    """Flat hexagonal specks lying on the surface at `z`, as one object."""
    corners = circle(radius, 6)
    vertices = [(x + dx, y + dy, PRINT_DEPTH / 2) for x, y in centers for dx, dy in corners]
    faces = [tuple(range(start, start + 6)) for start in range(0, len(vertices), 6)]
    obj = _solid(vertices, faces, "dots")
    obj.matrix_world = Matrix.Translation(at(0, 0, z)) @ MODEL_TO_BLENDER
    return obj


def print_text(text, name, x, y, z, size, spec, parent=None, right=(1, 0, 0), up=(0, 1, 0)):
    """Text centred on a point, facing right x up."""
    bpy.ops.object.text_add()
    obj = bpy.context.object
    obj.data.body = text
    obj.data.size = size
    obj.data.resolution_u = 3
    obj.data.font = bpy.data.fonts.load(FONT, check_existing=True)
    obj.data.extrude = PRINT_DEPTH
    obj.data.align_x = "CENTER"
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    corners = [v.co for v in obj.data.vertices]
    middle = [(min(c[n] for c in corners) + max(c[n] for c in corners)) / 2 for n in (0, 1)]
    obj.data.transform(Matrix.Translation((-middle[0], -middle[1], 0)))
    right, up = Vector(right).normalized(), Vector(up).normalized()
    turn = Matrix((right, up, right.cross(up))).transposed().to_4x4()
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER @ turn
    return finish(obj, name, spec, parent)


def key(outline, base, rise, name, spec, edge=0.07, triangles=1_100, tilt=(0.0, 0.0)):
    """Button with a traced outline and a softened flat top; `tilt` is the
    slope of the top along x and y about the outline's middle."""
    outline = np.asarray(outline, float)
    low, high = outline.min(axis=0), outline.max(axis=0)
    cx, cy = (low + high) / 2

    def solid(x, y, z):
        sides = polygon_distance(outline, x[..., 0], y[..., 0])[..., None]
        top = base + rise + tilt[0] * (x - cx) + tilt[1] * (y - cy)
        return intersect(intersect(sides, z - top, edge), base - 0.25 - z)

    box = (*(low - 0.1), base - 0.35), (*(high + 0.1), base + rise + 0.2)
    obj = mesh_field(solid, *box, 0.03, triangles)
    obj.data.transform(Matrix.Translation((-cx, -cy, -base)))
    obj.matrix_world = Matrix.Translation(at(cx, cy, base)) @ MODEL_TO_BLENDER
    return finish(obj, name, spec)


def round_button(name, x, y, z, radius, rise, spec, edge=0.09):
    """Flat round button with a rounded rim."""
    rim = [
        (radius - edge * (1 - math.cos(a)), rise - edge * (1 - math.sin(a)))
        for a in (math.pi / 2 * step / 5 for step in range(6))
    ]
    return finish(lathe([(radius, -0.25)] + rim + [(0.02, rise)], x, y, z, 40), name, spec)


def face_buttons(cx, cy, z, spread, radius, rise, spec, symbol, line, mono=None):
    """The triangle, circle, cross and square around a point. `symbol` is the
    half size of the square; `mono` prints all four in one colour."""
    shapes = {
        "button_triangle": [[(0, 1.2 * symbol), (1.12 * symbol, -0.78 * symbol), (-1.12 * symbol, -0.78 * symbol)]],
        "button_circle": [circle(1.12 * symbol)],
        "button_square": [[(symbol, symbol), (-symbol, symbol), (-symbol, -symbol), (symbol, -symbol)]],
        "button_cross": [[(-symbol, -symbol), (symbol, symbol)], [(-symbol, symbol), (symbol, -symbol)]],
    }
    for name, (dx, dy, color_name, color) in FACE_SYMBOLS.items():
        x, y = cx + dx * spread, cy + dy * spread
        cap = round_button(name, x, y, z, radius, rise, spec)
        ink = mono or (color_name, color, 0.4)
        for index, points in enumerate(shapes[name]):
            line_mesh = stroke(points, line, x, y, z + rise, closed=len(points) > 2)
            finish(line_mesh, f"legend_{name}_{index}", ink, cap)


def dpad_keys(cx, cy, z, near, far, half_width, rise, spec, shoulder=0.36, slope=0.06):
    """Four separate direction keys, each a rectangle pointed toward the
    middle. `near` is where the points end and `far` the outer edge."""
    key_shape = [
        (half_width, far), (-half_width, far), (-half_width, near + shoulder),
        (-0.06, near), (0.06, near), (half_width, near + shoulder),
    ]
    keys = {}
    for name, direction in DIRECTIONS.items():
        outline = shifted(turned(key_shape, direction), cx, cy)
        tilt = (slope * direction[0], slope * direction[1])
        keys[name] = key(outline, z, rise, f"dpad_{name}", spec, tilt=tilt)
    return keys


def arrow(size, direction):
    return turned([(0, size), (size, -size * 0.6), (-size, -size * 0.6)], direction)


def cross_outline(reach, half_width):
    """Outline of a plus sign around the origin."""
    r, w = reach, half_width
    return [(w, r), (-w, r), (-w, w), (-r, w), (-r, -w), (-w, -w), (-w, -r), (w, -r), (w, -w), (r, -w), (r, w), (w, w)]
