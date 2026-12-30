"""Parts shared by the models of whole cabinet controls: bent tubes, sculpted
boxes, pedals and buttons with their number on the cap.
"""

import bpy
import numpy as np

from arcadekit import RED, YELLOW, build_button
from modelkit import at, finish
from nintendokit import circle, plate, rounded_box
from sdfkit import intersect, mesh_field
from segakit import mark, write
from tracekit import region, settle

BLACK = ("cabinet_black", (0.018, 0.018, 0.02), 0.5)
RUBBER = ("rubber", (0.012, 0.012, 0.013), 0.65)
STEEL = ("cabinet_steel", (0.42, 0.425, 0.43), 0.35)
HOLE = ("hole", (0.004, 0.004, 0.004), 0.8)
WHITE = ("legend_white", (0.82, 0.82, 0.82), 0.5)


def tube(path, radius, name, spec, parent=None, closed=False):
    """Round bar through the points of `path`, in model space."""
    curve = bpy.data.curves.new("tube", "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = 6
    curve.use_fill_caps = True
    spline = curve.splines.new("POLY")
    spline.points.add(len(path) - 1)
    for point, position in zip(spline.points, path):
        point.co = (*at(*position), 1)
    spline.use_cyclic_u = closed
    obj = bpy.data.objects.new("tube", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    bpy.ops.object.origin_set(type="ORIGIN_GEOMETRY", center="BOUNDS")
    return finish(obj, name, spec, parent)


def curve_through(points, steps=8):
    """Open Catmull-Rom curve through 3D points."""
    points = np.asarray(points, float)
    padded = np.vstack([2 * points[0] - points[1], points, 2 * points[-1] - points[-2]])
    result = []
    for p0, p1, p2, p3 in zip(padded, padded[1:], padded[2:], padded[3:]):
        for t in np.linspace(0, 1, steps, endpoint=False):
            result.append(0.5 * (
                2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t**2 + (3 * p1 - p0 - 3 * p2 + p3) * t**3
            ))
    return [tuple(point) for point in result + [points[-1]]]


def block(name, outline, back, front, spec, edge=0.4, cell=0.14, budget=8_000, slope=(0, 0), parent=None):
    """Solid between two depths with rounded edges. `slope` is how much the
    front rises for every centimetre to the right and up."""
    (left, bottom), (right, top) = np.min(outline, axis=0), np.max(outline, axis=0)
    rise = abs(slope[0]) * max(abs(left), abs(right)) + abs(slope[1]) * max(abs(bottom), abs(top))

    def solid(x, y, z):
        face = front + slope[0] * x + slope[1] * y
        return intersect(intersect(region(outline, x, y), z - face, edge), back - z, edge / 2)

    low, high = (left - 0.3, bottom - 0.3, back - 0.3), (right + 0.3, top + 0.3, front + rise + 0.3)
    return settle(finish(mesh_field(solid, low, high, cell, budget), name, spec, parent))


def numbered_button(number, x, y, top, radius=1.45, spec=RED):
    cap = build_button(f"button_{number}", x, y, radius, spec, top)
    write(str(number), x, y, 0.5 * radius * len(str(number)) ** 0.5, 0.62 * radius, WHITE, cap)


def named_button(name, x, y, top, panel, radius=1.35):
    build_button(f"button_{name}", x, y, radius, YELLOW, top)
    write(name.upper(), x, y - radius - 0.65, 2.3, 0.55, WHITE, panel, name=f"label_{name}")


def pedal(name, x, y, half_width, half_height, z, rows):
    """Studded metal pedal hanging from an arm."""
    outline = rounded_box(x - half_width, y - half_height, x + half_width, y + half_height, 0.5)
    face = finish(plate([outline], z - 0.45, z, 0.12), name, STEEL)
    pitch = (2 * half_height - 1.5) / (rows - 1)
    studs = [
        circle(x + side * half_width * 0.5, y + (row - (rows - 1) / 2) * pitch, 0.27, 18)
        for row in range(rows) for side in (-1, 1)
    ]
    mark(studs, f"legend_{name}", HOLE, face)
    tube([(x, y, z - 0.4), (x, y + half_height * 0.6, z - 2.2), (x, y + half_height + 2.5, z - 3)], 0.45,
         f"arm_{name}", BLACK, face)
