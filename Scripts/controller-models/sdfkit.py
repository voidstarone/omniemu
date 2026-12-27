"""Sculpting with signed distance fields for controller shells.

A field is a function of numpy arrays (x, y, z) in model space that is
negative inside the solid. Fields blend, cut and seam cleanly, which
overlapping primitives cannot. `mesh_field` turns one into a mesh.
"""

import bpy
import numpy as np

from modelkit import MODEL_TO_BLENDER


def smooth_curve(points, steps=10):
    """Closed Catmull-Rom curve through the points."""
    points = np.asarray(points, float)
    before, after, later = (np.roll(points, shift, axis=0) for shift in (1, -1, -2))
    t = np.linspace(0, 1, steps, endpoint=False)[None, :, None]
    p0, p1, p2, p3 = (p[:, None, :] for p in (before, points, after, later))
    curve = 0.5 * (
        2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t**2 + (3 * p1 - p0 - 3 * p2 + p3) * t**3
    )
    return curve.reshape(-1, 2)


def polygon_distance(polygon, u, v):
    """Signed distance from (u, v) to a closed 2D polygon."""
    u, v = np.broadcast_arrays(u, v)
    nearest = np.full(u.shape, np.inf)
    inside = np.zeros(u.shape, bool)
    for (ax, ay), (bx, by) in zip(polygon, np.roll(polygon, -1, axis=0)):
        ex, ey = bx - ax, by - ay
        along = np.clip(((u - ax) * ex + (v - ay) * ey) / (ex * ex + ey * ey + 1e-12), 0, 1)
        nearest = np.minimum(nearest, (u - ax - along * ex) ** 2 + (v - ay - along * ey) ** 2)
        if ay != by:
            inside ^= ((ay > v) != (by > v)) & (u < ex * (v - ay) / ey + ax)
    return np.where(inside, -1, 1) * np.sqrt(nearest)


def intersect(a, b, radius=0.0):
    """Both solids at once, the shared edge rounded to `radius`."""
    if radius == 0:
        return np.maximum(a, b)
    a, b = a + radius, b + radius
    return np.minimum(np.maximum(a, b), 0) + np.hypot(np.maximum(a, 0), np.maximum(b, 0)) - radius


def subtract(a, b, radius=0.0):
    return intersect(a, -b, radius)


def smoothstep(low, high, value):
    t = np.clip((value - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def mesh_field(field, low, high, cell, triangles=None):
    """Meshes the zero surface inside a box with naive surface nets, then
    reduces it to about `triangles`."""
    axes = [np.arange(a, b + cell, cell) for a, b in zip(low, high)]
    values = field(*np.meshgrid(*axes, indexing="ij", sparse=True))
    values = np.broadcast_to(values, [len(axis) for axis in axes])
    solid = values < 0
    total = np.zeros([n - 1 for n in values.shape] + [3])
    count = np.zeros([n - 1 for n in values.shape])
    corners = [(i, j, k) for i in (0, 1) for j in (0, 1) for k in (0, 1)]

    def corner(array, c):
        return array[tuple(slice(o, n - 1 + o) for o, n in zip(c, array.shape))]

    for a in corners:
        for axis in range(3):
            if a[axis]:
                continue
            b = tuple(o + (axis == n) for n, o in enumerate(a))
            va, vb = corner(values, a), corner(values, b)
            crosses = corner(solid, a) != corner(solid, b)
            with np.errstate(divide="ignore", invalid="ignore"):
                along = np.where(crosses, va / (va - vb), 0)
            for n in range(3):
                total[..., n] += crosses * (a[n] + (along if n == axis else 0))
            count += crosses
    active = count > 0
    index = np.full(count.shape, -1)
    index[active] = np.arange(active.sum())
    cells = np.argwhere(active)
    vertices = np.array(low) + (cells + total[active] / count[active][:, None]) * cell

    faces = []
    for axis in range(3):
        near = [slice(None)] * 3
        far = [slice(None)] * 3
        near[axis], far[axis] = slice(0, -1), slice(1, None)
        first, second = solid[tuple(near)], solid[tuple(far)]
        u, v = (axis + 1) % 3, (axis + 2) % 3
        edges = np.argwhere(first != second)
        edges = edges[(edges[:, u] > 0) & (edges[:, v] > 0) & (edges[:, u] < count.shape[u]) & (edges[:, v] < count.shape[v])]
        ring = []
        for du, dv in ((-1, -1), (0, -1), (0, 0), (-1, 0)):
            at_cell = edges.copy()
            at_cell[:, u] += du
            at_cell[:, v] += dv
            ring.append(index[tuple(at_cell.T)])
        quads = np.stack(ring, axis=1)
        outward = first[tuple(edges.T)]
        quads[~outward] = quads[~outward][:, ::-1]
        faces.append(quads)
    faces = np.concatenate(faces)

    mesh = bpy.data.meshes.new("field")
    mesh.from_pydata(vertices.tolist(), [], faces.tolist())
    obj = bpy.data.objects.new("field", mesh)
    bpy.context.collection.objects.link(obj)
    obj.matrix_world = MODEL_TO_BLENDER
    bpy.context.view_layer.objects.active = obj
    if triangles and len(faces) * 2 > triangles:
        modifier = obj.modifiers.new("decimate", "DECIMATE")
        modifier.ratio = triangles / (len(faces) * 2)
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    return obj
