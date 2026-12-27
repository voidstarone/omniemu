"""Shells, panels, caps and cables shared by the Sega controller models.

The Genesis, Saturn and Dreamcast pads are all a traced outline with a domed
face, gloss panels let into it and a seam between front and back halves.
"""

import math

import numpy as np
from mathutils import Vector

from modelkit import disc, finish, join
from nintendokit import lettering, shapes, stamp
from partskit import lathe
from sdfkit import intersect, mesh_field, smooth_curve, subtract
from tracekit import region, settle

FONTS = "/System/Library/Fonts/Supplemental"
SANS = f"{FONTS}/Arial Bold.ttf"
SEAM = 0.03


def mirrored(half, steps=8):
    """Smooth closed outline from the points of its right half, listed from
    the top middle to the bottom middle."""
    inner = [(x, y) for x, y in half if x > 0]
    return smooth_curve(half + [(-x, y) for x, y in reversed(inner)], steps)


def inside(outline):
    """Region of a sculpture bounded by a closed outline."""
    return lambda x, y, z: region(outline, x, y)


def bounds_of(outline, margin=0.15):
    low, high = np.min(outline, axis=0) - margin, np.max(outline, axis=0) + margin
    return (*low, *high)


def circle_region(cx, cy, radius):
    return lambda x, y, z: np.hypot(x - cx, y - cy) - radius


def capsule(x, y, cx, cy, half_length, radius, turn):
    """Distance to a round-ended slot turned by `turn` radians."""
    along = (x - cx) * math.cos(turn) + (y - cy) * math.sin(turn)
    across = (y - cy) * math.cos(turn) - (x - cx) * math.sin(turn)
    return np.hypot(np.maximum(np.abs(along) - half_length + radius, 0), across) - radius


def build_halves(shell, parting, panels, front_spec, back_spec, low, high, budget=(18_000, 5_000, 6_000)):
    """Meshes a sculpted shell as a front, a back and its inset panels.

    `parting(x, y)` is the height of the seam and `panels` maps a part name to
    (region, material, (left, bottom, right, top)). `budget` is the triangles
    for the front, the back and each panel. Returns the front."""

    def front(x, y, z):
        solid = shell(x, y, z)
        for area, _, _ in panels.values():
            solid = subtract(solid, area(x, y, z) - SEAM / 2, 0.05)
        return intersect(solid, parting(x, y) + SEAM / 2 - z, 0.05)

    def back(x, y, z):
        return intersect(shell(x, y, z), z - parting(x, y) + SEAM / 2, 0.05)

    body = settle(finish(mesh_field(front, low, high, 0.06, budget[0]), "body", front_spec))
    settle(finish(mesh_field(back, low, high, 0.08, budget[1]), "body_back", back_spec))
    for name, (area, spec, bounds) in panels.items():
        def panel(x, y, z, area=area):
            solid = intersect(shell(x, y, z), area(x, y, z) + SEAM / 2, 0.05)
            return intersect(solid, parting(x, y) + 0.1 - z)

        left, bottom, right, top = bounds
        near, far = (left, bottom, -0.6), (right, top, high[2])
        settle(finish(mesh_field(panel, near, far, 0.04, budget[2]), name, spec))
    return body


def flat_cap(name, x, y, z, radius, rise, spec, hollow=0.04, depth=0.3):
    """Cylindrical button with a rounded rim around a slightly hollow top."""
    edge = 0.08
    rim = [
        (radius - edge * (1 - math.cos(a)), rise - edge * (1 - math.sin(a)))
        for a in np.radians((0, 22, 45, 68, 90))
    ]
    top = [((radius - edge) * s, rise - hollow * (1 - s * s)) for s in (0.75, 0.4, 0.02)]
    return finish(lathe([(radius, -depth)] + rim + top, x, y, z), name, spec)


def capsule_button(name, x, y, z, half_length, radius, rise, turn, spec):
    """Round-topped bar standing `rise` above height `z`."""

    def bar(u, v, w):
        return intersect(intersect(capsule(u, v, x, y, half_length, radius, turn), w - z - rise, 0.12), z - 0.25 - w)

    reach = half_length + 0.1
    low, high = (x - reach, y - reach, z - 0.3), (x + reach, y + reach, z + rise + 0.1)
    return finish(mesh_field(bar, low, high, 0.03, 1_800), name, spec)


def write(text, x, y, width, height, spec, parent, turn=0.0, font=SANS, onto=None, name=None):
    """Prints text on whatever surface `parent` has at a point, turned by
    `turn` radians. On a control it becomes that control's legend."""
    right, up = (math.cos(turn), math.sin(turn), 0), (-math.sin(turn), math.cos(turn), 0)
    sheet = lettering(text, width, height, font=font)
    label = name or f"legend_{parent.name}"
    return stamp(sheet, label, spec, parent, (x, y, 0), right, up, onto)


def mark(outlines, name, spec, parent):
    """Prints filled shapes, given in model space, on a part."""
    return stamp(shapes(outlines), name, spec, parent, (0, 0, 0))


def triangle(x, y, size, turn):
    """Arrowhead pointing `turn` degrees away from the right."""
    corners = ((0.6, 0), (-0.4, 0.5), (-0.4, -0.5))
    c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
    return [(x + size * (u * c - v * s), y + size * (u * s + v * c)) for u, v in corners]


def build_cable(x, y, z, spec, direction=(0, 1, 0), radius=0.27, ribs=6, length=0.9):
    """Ribbed strain relief and the start of the lead."""
    normal = Vector(direction)
    start = Vector((x, y, z))

    def ring(offset, size, height):
        return disc(*(start + normal * offset), size, height, 0.03, normal=normal, segments=20)

    pieces = [ring(0.1 + 0.17 * n, radius * (1.75 - 0.05 * n), 0.1) for n in range(ribs)]
    pieces.append(ring(0.085 * ribs, radius * 1.3, 0.17 * ribs + 0.2))
    pieces.append(ring(0.17 * ribs + length / 2 - 0.1, radius, length))
    return finish(join(pieces), "cable", spec)


