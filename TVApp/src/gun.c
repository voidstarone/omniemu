#include "gun.h"
#include <string.h>

// From linux/input-event-codes.h, which a Mac does not have.
enum { TYPE_KEY = 1, TYPE_ABS = 3 };
enum { CODE_LEFT = 272, CODE_RIGHT = 273, CODE_MIDDLE = 274, CODE_Y = 21 };
enum { TRIGGER, SIDE, MAGAZINE, FRONT_BARREL, REAR_BARREL, AUX, STICK_PRESS, UP = 8, DOWN, RIGHT, LEFT };
enum { BOTH = 0, KEYS_END = 256, TAP_MS = 100 };

typedef struct { int code, button, player; } key;
// The d-pad and the stick do the same.
static const key KEYS[] = {
    {CODE_LEFT, TRIGGER, BOTH}, {CODE_RIGHT, SIDE, BOTH}, {CODE_MIDDLE, MAGAZINE, BOTH}, {7, REAR_BARREL, BOTH}, // 6
    {50, REAR_BARREL, BOTH}, // M, which a gun sent and no manual lists
    {2, FRONT_BARREL, 1}, {4, AUX, 1}, {16, STICK_PRESS, 1},                                                     // 1, 3, Q
    {103, UP, 1}, {20, UP, 1}, {19, UP, 1}, {108, DOWN, 1}, {CODE_Y, DOWN, 1}, {33, DOWN, 1},                    // T, R, Y, F
    {105, LEFT, 1}, {32, LEFT, 1}, {106, RIGHT, 1}, {34, RIGHT, 1},                                              // D, G
    {3, FRONT_BARREL, 2}, {5, AUX, 2}, {31, STICK_PRESS, 2},                                                     // 2, 4, S
    {22, UP, 2}, {23, UP, 2}, {47, DOWN, 2}, {37, DOWN, 2},                                                      // U, I, V, K
    {17, LEFT, 2}, {36, LEFT, 2}, {45, RIGHT, 2}, {38, RIGHT, 2},                                                // W, J, X, L
};

void gun_init(gun *g, int player) {
    memset(g, 0, sizeof *g);
    g->player = player;
    g->high[0] = g->high[1] = 1;
}

static const key *find(int code) {
    for (size_t i = 0; i < sizeof KEYS / sizeof *KEYS; i++) if (KEYS[i].code == code) return &KEYS[i];
    return 0;
}

static gun_change press(gun *g, const key *k, int is_down) {
    if (k->code == CODE_Y && g->player == 2) return GUN_NOTHING; // means nothing there
    if (k->player && k->code != CODE_Y && k->player != g->player) {
        // The switch was turned. What is down now would never be let go.
        g->player = k->player;
        g->buttons = 0;
        memset(g->keys_down, 0, sizeof g->keys_down);
    }
    // Two keys may stand for one button.
    uint8_t *down = &g->keys_down[k->button];
    if (is_down && k->code < KEYS_END) g->fresh |= (uint16_t)(1 << k->button);
    if (is_down) (*down)++;
    else if (*down) (*down)--;
    if (*down) g->buttons |= (uint16_t)(1 << k->button);
    else g->buttons &= (uint16_t)~(1 << k->button);
    return GUN_PRESSED;
}

gun_change gun_event(gun *g, int type, int code, int value) {
    if (type == TYPE_ABS && (code == 0 || code == 1)) {
        g->aim[code] = value;
        return GUN_MOVED;
    }
    const key *k = type == TYPE_KEY && value <= 1 ? find(code) : 0; // 2 is a repeat
    return k ? press(g, k, value) : GUN_NOTHING;
}

// A gun that sees nothing sends the lowest value on both axes. That is the corner of the
// screen, beside the game's picture, so it counts as a shot off the screen.
static uint16_t axis(const gun *g, int i) {
    int range = g->high[i] - g->low[i], at = g->aim[i] - g->low[i];
    if (range <= 0 || at < 0) return 0;
    return (uint16_t)(at >= range ? GUN_AXIS_MAXIMUM : (int64_t)at * GUN_AXIS_MAXIMUM / range);
}

int gun_hold_taps(gun *g, int64_t now_ms) {
    uint16_t before = g->tapped;
    for (int i = 0; i < 16; i++) {
        uint16_t bit = (uint16_t)(1 << i);
        if (g->fresh & bit) { g->tapped |= bit; g->tapped_until[i] = now_ms + TAP_MS; }
        else if (now_ms >= g->tapped_until[i]) g->tapped &= (uint16_t)~bit;
    }
    g->fresh = 0;
    return g->tapped != before;
}

void gun_report(const gun *g, uint8_t out[GUN_REPORT]) {
    memset(out, 0, GUN_REPORT);
    out[0] = 1;
    for (int i = 0; i < 2; i++) {
        uint16_t v = axis(g, i);
        out[1 + i * 2] = (uint8_t)v;
        out[2 + i * 2] = (uint8_t)(v >> 8);
    }
    uint16_t buttons = g->buttons | g->tapped;
    out[9] = (uint8_t)buttons;
    out[10] = (uint8_t)(buttons >> 8);
}

void gun_gate_pass(gun_gate *gate, int menu_is_open, uint8_t report[GUN_REPORT]) {
    if (menu_is_open) gate->is_shut = 1;
    else if (!report[9] && !report[10]) gate->is_shut = 0;
    if (gate->is_shut) report[9] = report[10] = 0;
}
