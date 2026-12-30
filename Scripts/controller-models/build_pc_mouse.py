"""Builds a boxy two-button serial mouse and exports it as USDZ.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/controller-models/build_pc_mouse.py \
        -- Scripts/console-icons/pc_mouse.usdz

Only the DOS picture in the console list is drawn from it, so it is not in the
app. Shaped after an angled photo of a Microsoft serial mouse from around 1990,
without its lettering and sticker. The top faces +z and the buttons +y. Units
are centimetres.
"""

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from modelkit import (  # noqa: E402
    MODEL_TO_BLENDER, at, export, finish, output_path, slab, start_empty_scene,
)
from nintendokit import hermite, srgb  # noqa: E402
from sdfkit import intersect, mesh_field, subtract  # noqa: E402
from tracekit import arc, clean, region, settle  # noqa: E402

BEIGE = ("shell", srgb("#dfd3b8"), 0.45)
SEAM = ("seam", srgb("#6b4a22"), 0.9)
CORD = ("cord", srgb("#8d827b"), 0.6)

HALF_WIDTH, FRONT, REAR = 3.05, 5.3, -5.3
CORNER = 0.75
# Half the width of the grooves between the parts.
GROOVE = 0.035
# The buttons meet the palm rest here, and each other in the middle.
BUTTONS_END = 1.35

# Along the mouse: (y, height of the top, height of the seam on the sides).
PROFILE = np.array([
    (-5.4, 2.75, 1.75), (-4.0, 3.2, 2.0), (-2.2, 3.4, 2.08), (0.0, 3.15, 1.85),
    (1.8, 2.7, 1.45), (3.6, 2.25, 1.08), (5.4, 1.95, 0.95),
])


def along(column, y):
    return hermite(PROFILE[:, 0], PROFILE[:, column], np.clip(y, PROFILE[0, 0], PROFILE[-1, 0]))


def footprint():
    """Square at the buttons, a flat arch at the palm."""
    front = arc(HALF_WIDTH - CORNER, FRONT - CORNER, CORNER, 0, 90) + arc(
        -HALF_WIDTH + CORNER, FRONT - CORNER, CORNER, 90, 180)
    depth = 2.5
    arch = [
        (HALF_WIDTH * math.copysign(abs(math.cos(a)) ** 0.8, math.cos(a)), REAR + depth * (1 - abs(math.sin(a)) ** 0.8))
        for a in np.linspace(math.pi, 2 * math.pi, 40)
    ]
    return front + arch


OUTLINE = footprint()


def body(x, y, z):
    walls = region(OUTLINE, x, y)
    # The top sags toward the sides a little.
    top = along(1, y) - 0.02 * x**2
    return intersect(intersect(walls, z - top, 0.36), -z, 0.12)


def part(name, cut, spec=BEIGE, triangles=14_000):
    low, high = (-3.3, -5.5, -0.1), (3.3, 5.5, 3.6)
    piece = mesh_field(lambda x, y, z: cut(body(x, y, z), x, y, z), low, high, 0.045, triangles)
    return settle(finish(clean(piece, 0.8), name, spec))


def build_shell():
    edge = 0.045
    part("core", lambda solid, x, y, z: solid + 0.1, SEAM, 6_000)

    def base(solid, x, y, z):
        solid = intersect(solid, z - along(2, y) + GROOVE, edge)
        # The notch the cord leaves through.
        notch = np.maximum(np.maximum(np.abs(x) - 0.33, 4.9 - y), 0.3 - z)
        return subtract(solid, notch, 0.03)

    def upper(solid, x, y, z):
        return intersect(solid, along(2, y) + GROOVE - z, edge)

    part("base", base)
    part("palm_rest", lambda s, x, y, z: intersect(upper(s, x, y, z), y - BUTTONS_END + GROOVE, edge))
    for name, side in (("button_left", -1), ("button_right", 1)):
        part(name, lambda s, x, y, z: intersect(
            intersect(upper(s, x, y, z), BUTTONS_END + GROOVE - y, edge), GROOVE - side * x, edge), triangles=9_000)


def build_rib():
    """The thin raised line that tells the left button by touch."""
    start, end = 1.9, 4.5
    height = float(along(1, np.array([(start + end) / 2]))[0])
    slope = float(np.diff(along(1, np.array([start, end])))[0] / (end - start))
    rib = slab(0, 0, 0, (0.07, end - start, 0.1), 0.03)
    rib.matrix_world = (
        Matrix.Translation(at(-0.3, (start + end) / 2, height + 0.03))
        @ MODEL_TO_BLENDER @ Matrix.Rotation(math.atan(slope), 4, "X")
    )
    finish(rib, "rib", BEIGE)


def tube(points, radius, segments=20):
    """A round cord through the points."""
    curve = bpy.data.curves.new("cord", "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth = radius
    curve.bevel_resolution = segments // 4
    curve.use_fill_caps = True
    spline = curve.splines.new("POLY")
    spline.points.add(len(points) - 1)
    for point, position in zip(spline.points, points):
        point.co = (*at(*position), 1)
    obj = bpy.data.objects.new("cord", curve)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.convert(target="MESH")
    return bpy.context.object


def build_cord():
    finish(slab(0, 5.12, 0.62, (0.6, 0.3, 0.56), 0.06), "cord_collar", BEIGE)
    start, bend, pull, end = (np.array(p) for p in ((0, 5.0, 0.6), (0, 6.9, 0.6), (0.7, 7.5, 0.24), (2.2, 7.5, 0.24)))
    points = [
        (1 - t)**3 * start + 3 * t * (1 - t)**2 * bend + 3 * t * t * (1 - t) * pull + t**3 * end
        for t in np.linspace(0, 1, 40)
    ]
    finish(tube(points, 0.23), "cord", CORD)


def main():
    start_empty_scene()
    build_shell()
    build_rib()
    build_cord()
    export(output_path(), root="mouse")


main()
