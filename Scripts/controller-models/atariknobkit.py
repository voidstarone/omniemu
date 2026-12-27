"""The housing the Atari 2600's paddle (CX30) and driving controller (CX20)
share: a knob on a tapered box with one button on its left side.

Proportions are measured on photos of both, one from nearly straight above
and several from the side, taking the knob as 4.4 cm across. Object names are
the contract with the app. Units are centimetres.
"""

import math

import numpy as np

from atarikit import BLACK, GLOSS_BLACK, SCREW, cable_stub, loft, place
from modelkit import disc, finish, join
from partskit import lathe
from sdfkit import intersect, mesh_field, polygon_distance
from tracekit import bend, plate, rounded

SILVER = ("silver", (0.62, 0.62, 0.62), 0.4)

FACE, FLOOR, SEAM = 1.0, -1.15, -0.55
KNOB = (0.0, 0.35)
KNOB_RADIUS = 2.2
COLLAR_TOP = 1.95
LABEL = (0.0, -3.72)
BUTTON = (-3.12, 2.7)

# Corners of the right half of the plan, from the bottom edge to the cable.
_CORNERS = [(2.15, -5.15), (3.22, 4.45)]
_BULGE = {"bottom": 0.22, "side": 0.36, "top": 0.5}


def _bow(start, end, bulge, steps=14):
    """An edge between two corners, bowing outward (to the right of the way
    it runs)."""
    start, end = np.array(start), np.array(end)
    along = end - start
    outward = np.array([along[1], -along[0]]) / np.hypot(*along)
    return [tuple(start + along * t + outward * bulge * 4 * t * (1 - t)) for t in np.linspace(0, 1, steps + 1)]


def _build_plan():
    (low_x, low_y), (high_x, high_y) = _CORNERS
    corners = [(-low_x, low_y), (low_x, low_y), (high_x, high_y), (-high_x, high_y)]
    bulges = (_BULGE["bottom"], _BULGE["side"], _BULGE["top"], _BULGE["side"])
    edges = [_bow(corners[n], corners[(n + 1) % 4], bulge) for n, bulge in enumerate(bulges)]
    # Straight cuts across each corner would show, so curves join the edges.
    points = []
    for n, edge in enumerate(edges):
        following = edges[(n + 1) % 4]
        points += edge[2:-1]
        points += bend(edge[-2], edge[-1], following[1])[1:-1]
        points.append(following[1])
    return points


PLAN = _build_plan()

def _plan(x, y):
    return polygon_distance(np.asarray(PLAN), x[..., 0], y[..., 0])[..., None]


def _top(x, y, z):
    solid = intersect(_plan(x, y), z - FACE, 0.42)
    # The collar the knob stands in runs out into the face all around.
    radius = np.hypot(x - KNOB[0], y - KNOB[1])
    slope = np.clip((COLLAR_TOP - z) / (COLLAR_TOP - FACE), 0, 1)
    collar = intersect(radius - 2.4 - 0.22 * slope - 0.45 * slope**4, z - COLLAR_TOP, 0.1) * 0.85
    collar = np.maximum(collar, _plan(x, y) + 0.06)
    return intersect(np.minimum(solid, collar), SEAM + 0.03 - z, 0.05)


def _bottom(x, y, z):
    return intersect(intersect(_plan(x, y) + 0.09, z - SEAM + 0.03, 0.05), FLOOR - z, 0.25)


def _outline(half_top, half_bottom, half_height, radius):
    """Label outline: a trapezoid following the sides of the housing."""
    return rounded([
        (-half_bottom, -half_height), (half_bottom, -half_height), (half_top, half_height), (-half_top, half_height),
    ], radius)


def _build_label():
    def moved(outline):
        return [(x + LABEL[0], y + LABEL[1]) for x, y in outline]

    finish(plate([moved(_outline(2.0, 1.72, 0.95, 0.24))], FACE + 0.03, 0.06), "label", GLOSS_BLACK)
    edge = [moved(_outline(1.95, 1.68, 0.9, 0.22)), moved(_outline(1.91, 1.65, 0.865, 0.2))]
    finish(plate(edge, FACE + 0.04, 0.04), "label_edge", SILVER)


def _build_knob():
    skirt = [(2.12, 1.7), (2.12, 2.5), (2.16, 2.55)]
    crown = [
        (KNOB_RADIUS, 2.6), (KNOB_RADIUS, 3.42), (KNOB_RADIUS - 0.05, 3.55), (KNOB_RADIUS - 0.17, 3.62),
        (1.88, 3.62), (1.84, 3.52), (1.76, 3.5), (1.73, 3.56), (0.02, 3.56),
    ]
    knob = finish(lathe(skirt + crown, *KNOB, 0, 96), "knob", GLOSS_BLACK)
    gap = [(2.3, 1.8), (2.3, COLLAR_TOP + 0.01), (0.02, COLLAR_TOP + 0.01)]
    finish(lathe(gap, *KNOB, 0, 64), "knob_gap", SCREW)
    # Grips all around, sunk into the crown on the real one; thin ribs look
    # the same and keep the knob one lathe.
    ribs = 60
    pieces = []
    for rib in range(ribs):
        turn = 2 * math.pi * rib / ribs
        half = 0.055
        outline = [(-half, 0.0), (half, 0.0), (half, 0.075), (-half, 0.075)]
        piece = loft([(outline, 0.0), (outline, 0.8), ([(u, v * 0.3) for u, v in outline], 0.88)], 0, 0, 0)
        reach = KNOB_RADIUS - 0.015
        place(piece, KNOB[0] - reach * math.sin(turn), KNOB[1] + reach * math.cos(turn), 2.66, roll=turn)
        pieces.append(piece)
    return knob, pieces


def _build_button(spec):
    """Stands out of the left side, whose slope it follows."""
    lean = math.atan2(0.2, 1.9)
    outline = rounded([(-0.62, -0.95), (0.6, -0.95), (0.6, 0.95), (-0.62, 0.95)], 0.13)
    inner = [(u * 0.93, v * 0.95) for u, v in outline]
    sections = [(inner, -0.62), (outline, -0.54), (outline, 0.5), (inner, 0.62)]
    finish(loft(sections, *BUTTON, 0.12, roll=-lean), "button_fire", spec)


def build(button_spec, print_label):
    """Everything both have; `print_label` prints on the label, given the
    height of its face."""
    low, high = (-3.4, -5.7, -0.7), (3.4, 5.3, 2.1)
    finish(mesh_field(_top, low, high, 0.055, 26_000), "body", BLACK)
    finish(mesh_field(_bottom, (-3.4, -5.7, -1.3), (3.4, 5.3, -0.4), 0.07, 6_000), "body_back", BLACK)
    _build_label()
    knob, ribs = _build_knob()
    finish(join(ribs), "knob_ribs", GLOSS_BLACK, knob)
    _build_button(button_spec)
    for x, y in ((-1.6, 3.6), (1.6, 3.6), (0, -4.2)):
        finish(disc(x, y, FLOOR, 0.3, 0.04, 0.01, segments=24), "screw_hole", SCREW)
    cable_stub(1.5, 4.75, -0.1, 0.36, 1.3)
    print_label(LABEL, FACE + 0.03)
