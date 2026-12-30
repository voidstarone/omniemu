#include "box.h"
#include <math.h>

#define QUARTER ((float)M_PI / 2)
#define EYE_DISTANCE 2.6f // per longest side
enum { STRIPS_PER_CORNER = 6 };

typedef struct { float x, y, z; } vector;

// y points down and z to the viewer.
static vector about_x(vector v, float a) { return (vector){v.x, v.y * cosf(a) - v.z * sinf(a), v.y * sinf(a) + v.z * cosf(a)}; }
static vector about_y(vector v, float a) { return (vector){v.x * cosf(a) + v.z * sinf(a), v.y, -v.x * sinf(a) + v.z * cosf(a)}; }
static vector about_z(vector v, float a) { return (vector){v.x * cosf(a) - v.y * sinf(a), v.x * sinf(a) + v.y * cosf(a), v.z}; }

// Where a side is on the box: `away` from the middle, turned about each axis, then moved along the front.
typedef struct { float w, h, away, x, y, z; float right, down; } place;

typedef struct { area front; float depth, eye, yaw, pitch; } view;

static vector turned(const view *v, const place *p, vector at) {
    at = about_z(about_y(about_x(at, p->x), p->y), p->z);
    return about_x(about_y(at, v->yaw), v->pitch);
}

static vector seen(const view *v, const place *p, float x, float y) {
    vector moved = about_x(about_y((vector){p->right, p->down, 0}, v->yaw), v->pitch), at = turned(v, p, (vector){x, y, p->away});
    // The front of a box that is not turned is at the screen.
    return (vector){at.x + moved.x, at.y + moved.y, at.z + moved.z - v->depth / 2};
}

static int is_visible(const view *v, const place *p) {
    vector middle = seen(v, p, 0, 0), looks = turned(v, p, (vector){0, 0, 1});
    return looks.z * (v->eye - middle.z) - looks.x * middle.x - looks.y * middle.y > 0.001f;
}

static box_quad quad(const view *v, const place *p, box_side side) {
    box_quad q = {.side = side, .brightness = fmaxf(turned(v, p, (vector){0, 0, 1}).z, 0)};
    float middle_x = v->front.x + v->front.w / 2, middle_y = v->front.y + v->front.h / 2;
    for (int i = 0; i < 4; i++) {
        vector at = seen(v, p, p->w * ((float)(i & 1) - 0.5f), p->h * ((float)(i >> 1) - 0.5f));
        float w = 1 - at.z / v->eye;
        q.corners[i] = (box_point){at.x + middle_x * w, at.y + middle_y * w, w};
    }
    return q;
}

static int add_strips(const view *v, float radius, box_quad *out) {
    const float step = QUARTER / STRIPS_PER_CORNER;
    int count = 0;
    for (int i = 0; i < 4 * STRIPS_PER_CORNER; i++) {
        float angle = ((float)i + 0.5f) * step;
        place p = {.w = v->depth, .h = 2 * radius * tanf(step / 2) + 0.6f, // a little longer, so that no gaps show
                   .away = radius * cosf(step / 2), .y = QUARTER, .z = angle,
                   .right = (v->front.w / 2 - radius) * (cosf(angle) > 0 ? 1 : -1),
                   .down = (v->front.h / 2 - radius) * (sinf(angle) > 0 ? 1 : -1)};
        if (is_visible(v, &p)) out[count++] = quad(v, &p, BOX_CORNER);
    }
    return count;
}

int box_quads(const box_shape *shape, area front, float yaw, float pitch, box_quad out[BOX_QUADS]) {
    const float w = front.w, h = front.h, d = h * shape->depth, degree = (float)M_PI / 180;
    const view v = {front, d, fmaxf(fmaxf(w, h), 1) * EYE_DISTANCE, yaw * degree, pitch * degree};
    const place places[BOX_CORNER] = {
        [BOX_FRONT] = {.w = w, .h = h, .away = d / 2}, [BOX_BACK] = {.w = w, .h = h, .away = d / 2, .y = 2 * QUARTER},
        [BOX_SPINE] = {.w = d, .h = h, .away = w / 2, .y = -QUARTER}, [BOX_RIGHT] = {.w = d, .h = h, .away = w / 2, .y = QUARTER},
        [BOX_TOP] = {.w = w, .h = d, .away = h / 2, .x = QUARTER}, [BOX_BOTTOM] = {.w = w, .h = d, .away = h / 2, .x = -QUARTER},
    };
    // Beside the top, right, bottom and left edge of each side's picture.
    static const box_side neighbours[BOX_CORNER][4] = {
        [BOX_FRONT] = {BOX_TOP, BOX_RIGHT, BOX_BOTTOM, BOX_SPINE}, [BOX_BACK] = {BOX_TOP, BOX_SPINE, BOX_BOTTOM, BOX_RIGHT},
        [BOX_SPINE] = {BOX_TOP, BOX_FRONT, BOX_BOTTOM, BOX_BACK}, [BOX_RIGHT] = {BOX_TOP, BOX_BACK, BOX_BOTTOM, BOX_FRONT},
        [BOX_TOP] = {BOX_BACK, BOX_RIGHT, BOX_FRONT, BOX_SPINE}, [BOX_BOTTOM] = {BOX_FRONT, BOX_RIGHT, BOX_BACK, BOX_SPINE},
    };
    int count = shape->corner > 0 ? add_strips(&v, h * shape->corner, out) : 0;
    int is_shown[BOX_CORNER];
    for (int s = 0; s < BOX_CORNER; s++) is_shown[s] = is_visible(&v, &places[s]);
    for (int s = 0; s < BOX_CORNER; s++) {
        if (!is_shown[s]) continue;
        out[count] = quad(&v, &places[s], (box_side)s);
        for (int e = 0; e < 4; e++) if (!is_shown[neighbours[s][e]]) out[count].outline |= 1 << e;
        count++;
    }
    return count;
}

area box_bounds(const box_quad *quads, int count) {
    float left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
    for (int i = 0; i < count * 4; i++) {
        const box_point *p = &quads[i / 4].corners[i % 4];
        left = fminf(left, p->x / p->w); right = fmaxf(right, p->x / p->w);
        top = fminf(top, p->y / p->w); bottom = fmaxf(bottom, p->y / p->w);
    }
    return count ? (area){left, top, right - left, bottom - top} : (area){0};
}
