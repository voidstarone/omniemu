// A game's box turned in space and seen in perspective. Nothing here draws.
// The same as BoxGeometry.swift in OmniEmu; change both together.
#pragma once
#include "browser.h"

// The last one goes round the corners, where they are round.
typedef enum { BOX_FRONT, BOX_BACK, BOX_SPINE, BOX_RIGHT, BOX_TOP, BOX_BOTTOM, BOX_CORNER, BOX_SIDES } box_side;

typedef struct {
    float width, depth, corner; // per height
    float shade;                // how black a side is that is seen edge on
} box_shape;

typedef struct { float x, y, w; } box_point; // on screen at x / w, y / w

typedef struct {
    box_side side;
    box_point corners[4]; // of its picture: top left, top right, bottom left, bottom right
    float brightness;     // 1 when it looks at the viewer, 0 edge on
    int outline;          // a bit for each edge with nothing of the box beside it: top, right, bottom, left
} box_quad;

enum { BOX_QUADS = 30 };

// The sides in view of a box whose front fills `front` when it is not turned. In degrees: positive `yaw`
// brings the spine into view, positive `pitch` the bottom. Returns how many there are.
int box_quads(const box_shape *shape, area front, float yaw, float pitch, box_quad out[BOX_QUADS]);
area box_bounds(const box_quad *quads, int count);
