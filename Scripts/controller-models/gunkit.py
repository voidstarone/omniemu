"""Building blocks for light guns traced from a photo of their left side.

A gun points along -x with its left side toward the viewer (+z). Outlines are
in the photo's pixels; a `Trace` turns them into centimetres. Widths are half
widths, measured from the gun's middle plane to either side.
"""

from mathutils import Vector

from modelkit import disc
from tracekit import plate, recenter

LEFT, RIGHT = 1, -1


def smooth_outline(points, rounds=2):
    """Chaikin corner cutting: turns a coarse trace into a flowing curve."""
    for _ in range(rounds):
        cut = []
        for (ax, ay), (bx, by) in zip(points, points[1:] + points[:1]):
            cut.append((ax * 0.75 + bx * 0.25, ay * 0.75 + by * 0.25))
            cut.append((ax * 0.25 + bx * 0.75, ay * 0.25 + by * 0.75))
        points = cut
    return points


def side_plate(trace, outlines, half_width, edge, center_z=0.0):
    """Traced outlines (the first one solid, the rest holes) as thick as
    twice `half_width` around `center_z`, with rounded edges."""
    return recenter(plate(
        [trace.outline(outline) for outline in outlines], center_z + half_width, half_width * 2, edge
    ))


def side_button(trace, x, y, side, surface, radius, rise, edge=0.05):
    """A round button standing `rise` proud of a side wall `surface` away
    from the middle."""
    sink = 0.2
    cx, cy = trace(x, y)
    middle = side * (surface + (rise - sink) / 2)
    return disc(cx, cy, middle, radius, rise + sink, edge, normal=Vector((0, 0, side)))


def barrel(trace, x, y, radius, length, edge=0.05, z=0.0):
    """A cylinder along the gun around a point of the photo; `length` in cm."""
    cx, cy = trace(x, y)
    return disc(cx, cy, z, radius, length, edge, normal=Vector((1, 0, 0)), segments=64)
