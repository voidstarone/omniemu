#include "input.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "browser.h"
#include "sdl.h"

// Guide comes as blue, which this remote does not have: the TV keeps Guide itself from apps, so Magic Mapper turns it into that.
enum { NO_SCANCODE = 1, WEBOS_BACK = 482, WEBOS_BLUE = 489, REPEAT_FIRST_MS = 420, REPEAT_MS = 130 };
// Buttons in a gun's report.
enum { TRIGGER = 1 << 0, SIDE = 1 << 1, MAGAZINE = 1 << 2, FRONT = 1 << 3, AUX = 1 << 5, STICK = 1 << 6, UP = 1 << 8, DOWN = 1 << 9, RIGHT = 1 << 10, LEFT = 1 << 11 };
#define STILL 0.004f // of the screen: a hand is never quite still

static void on_key(const SDL_Keysym *key, input *out) {
    // The TV's own buttons have no scancode here, only a symbol.
    int code = key->scancode == NO_SCANCODE ? (int)key->sym : (int)key->scancode;
    switch (code) {
    case SDL_SCANCODE_LEFT: out->across--; out->remote_across--; break;
    case SDL_SCANCODE_RIGHT: out->across++; out->remote_across++; break;
    case SDL_SCANCODE_UP: out->down--; break;
    case SDL_SCANCODE_DOWN: out->down++; break;
    case SDL_SCANCODE_RETURN: case SDL_SCANCODE_KP_ENTER: out->ok = out->remote_ok = 1; break;
    case SDL_SCANCODE_ESCAPE: case WEBOS_BACK: out->back = out->remote_back = 1; break;
    case SDL_SCANCODE_F1: case WEBOS_BLUE: out->menu = 1; break;
    default: fprintf(stderr, "key %d\n", code);
    }
}

static void point(input *out, float x, float y, int is_held) {
    static float last_x, last_y;
    if (is_held) { out->drag_x += x - last_x; out->drag_y += y - last_y; }
    last_x = out->x = x;
    last_y = out->y = y;
    out->has_pointer = 1;
}

static void on_window(int event, input *out) {
    switch (event) {
    case SDL_WINDOWEVENT_HIDDEN: case SDL_WINDOWEVENT_MINIMIZED: case SDL_WINDOWEVENT_FOCUS_LOST: out->front = -1; break;
    case SDL_WINDOWEVENT_SHOWN: case SDL_WINDOWEVENT_RESTORED: case SDL_WINDOWEVENT_EXPOSED: case SDL_WINDOWEVENT_FOCUS_GAINED: out->front = 1; break;
    default: return;
    }
    fprintf(stderr, "window event %d\n", event);
}

static void on_event(const SDL_Event *e, input *out) {
    switch (e->type) {
    case SDL_QUIT: out->leaves = 1; break;
    case SDL_WINDOWEVENT: on_window(e->window.event, out); break;
    case SDL_KEYDOWN: out->front = 1; on_key(&e->key.keysym, out); break;
    case SDL_MOUSEMOTION:
        point(out, (float)e->motion.x / PIXELS_PER_POINT, (float)e->motion.y / PIXELS_PER_POINT, !!(e->motion.state & SDL_BUTTON_LMASK));
        break;
    case SDL_MOUSEBUTTONDOWN:
        if (e->button.button != SDL_BUTTON_LEFT) break;
        out->clicked = 1;
        point(out, (float)e->button.x / PIXELS_PER_POINT, (float)e->button.y / PIXELS_PER_POINT, 0);
        break;
    case SDL_MOUSEBUTTONUP: out->let_go |= e->button.button == SDL_BUTTON_LEFT; break;
    case SDL_MOUSEWHEEL: out->roll += (float)e->wheel.y; break;
    }
}

static void on_gun(const gun_view *g, int slot, input *out) {
    static Uint32 next_repeat[GUN_SLOTS];
    static float last_x[GUN_SLOTS], last_y[GUN_SLOTS];
    static int was_held[GUN_SLOTS];
    const uint16_t arrows = UP | DOWN | LEFT | RIGHT;
    uint16_t steps = g->pressed & arrows;
    Uint32 now = sdl.GetTicks();
    if (steps) next_repeat[slot] = now + REPEAT_FIRST_MS;
    else if ((g->held & arrows) && (Sint32)(now - next_repeat[slot]) >= 0) { steps = g->held & arrows; next_repeat[slot] = now + REPEAT_MS; }
    out->across += !!(steps & RIGHT) - !!(steps & LEFT);
    out->down += !!(steps & DOWN) - !!(steps & UP);
    out->ok |= !!(g->pressed & (FRONT | AUX | STICK));
    out->back |= !!(g->pressed & (MAGAZINE | SIDE));
    int is_held = !!(g->held & TRIGGER);
    out->let_go |= (was_held[slot] || g->pressed & TRIGGER) && !is_held;
    int drags = is_held && was_held[slot];
    was_held[slot] = is_held;
    if (!g->is_aimed) return;
    int moved = fabsf(g->x - last_x[slot]) > STILL || fabsf(g->y - last_y[slot]) > STILL;
    int shot = !!(g->pressed & TRIGGER);
    if (!moved && !shot) return;
    if (drags) { out->drag_x += (g->x - last_x[slot]) * POINTS_WIDE; out->drag_y += (g->y - last_y[slot]) * POINTS_HIGH; }
    last_x[slot] = g->x;
    last_y[slot] = g->y;
    if (out->clicked) return; // the other gun's shot counts first
    out->has_pointer = 1;
    out->x = g->x * POINTS_WIDE;
    out->y = g->y * POINTS_HIGH;
    out->clicked = shot;
}

void input_wait(gun_board *board, int wait_ms, event_listener also, input *out) {
    memset(out, 0, sizeof *out);
    SDL_Event e;
    for (int more = wait_ms ? sdl.WaitEventTimeout(&e, wait_ms) : sdl.PollEvent(&e); more; more = sdl.PollEvent(&e)) {
        on_event(&e, out);
        also.on_event(also.context, &e);
    }
    gun_board_take(board, out->gun);
    for (int i = 0; i < GUN_SLOTS; i++) {
        if (!out->gun[i].is_there) continue;
        out->guns++;
        on_gun(&out->gun[i], i, out);
    }
}
