#include "browser.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define TOP 28.0f
#define BAR_HEIGHT 34.0f
#define TITLE_HEIGHT 42.0f // with the line below it and the space after that
#define CAPTION_HEIGHT 48.0f
#define SHELF_GAP 26.0f
#define TILE_GAP 18.0f
#define FIRST_WIDTH 125.0f // before the picture is there
#define SPEED 11.0f        // of the way per second
#define EDGE 46.0f
#define EDGE_SPEED 620.0f
#define WHEEL_STEP 90.0f

int area_has(area a, float x, float y) { return x >= a.x && y >= a.y && x < a.x + a.w && y < a.y + a.h; }
static float limit(float v, float low, float high) { return v < low || high < low ? low : v > high ? high : v; }

static float tile_height(const shelf *s) { return s->is_recent ? CARD_HEIGHT : COVER_HEIGHT; }
static float shelf_height(const shelf *s) {
    return TITLE_HEIGHT + tile_height(s) + (s->is_recent ? 0 : CAPTION_HEIGHT) + SHELF_GAP;
}
int browser_has_button(const browser *b, int button) { return (button < BAR_PADS_HERE ? b->bar.games : b->bar.pads) >= 0; }
int browser_has_bar(const browser *b) { return b->bar.games >= 0 || b->bar.pads >= 0; }
static int first_button(const browser *b) { return b->bar.games >= 0 ? b->bar.games : b->bar.pads >= 0 ? b->bar.pads : 0; }
static float bar_room(const browser *b) { return browser_has_bar(b) ? BAR_HEIGHT + 16 : 0; }
static float top_of(const browser *b, int row) {
    float y = TOP + bar_room(b);
    for (int i = 0; i < row; i++) y += shelf_height(&b->games->shelves[i]);
    return y;
}
static float highest_y(const browser *b) { return fmaxf(top_of(b, b->games->count) + 10 - POINTS_HIGH, 0); }
static float left_of(const browser *b, int row, int column) {
    float x = SHELF_MARGIN;
    for (int i = 0; i < column; i++) x += b->shelves[row].widths[i] + TILE_GAP;
    return x;
}
static float highest_x(const browser *b, int row) {
    return fmaxf(left_of(b, row, b->games->shelves[row].count) - TILE_GAP + SHELF_MARGIN - POINTS_WIDE, 0);
}

void browser_free(browser *b) {
    for (int i = 0; i < SHELVES_MOST; i++) free(b->shelves[i].widths);
    memset(b, 0, sizeof *b);
}

static int find(const library *l, const char *token, int is_recent, int *row, int *column) {
    for (int s = 0; s < l->count; s++) {
        if (l->shelves[s].is_recent != is_recent) continue;
        for (int i = 0; i < l->shelves[s].count; i++)
            if (strcmp(l->shelves[s].games[i].token, token) == 0) { *row = s; *column = i; return 1; }
    }
    return 0;
}

void browser_set_bar(browser *b, bar_state bar) {
    b->bar = bar;
    if (!browser_has_bar(b)) { if (b->row == ROW_BAR && b->games && b->games->count) b->row = 0; }
    else if (b->row != ROW_BAR || !browser_has_button(b, b->bar_button)) b->bar_button = first_button(b);
}

void browser_show(browser *b, const library *games, bar_state bar) {
    int bar_button = b->bar_button;
    // The old library may be gone already.
    char token[TOKEN_SIZE] = "";
    int was_recent = 0, was_on_bar = b->games && b->row == ROW_BAR;
    const game *before = browser_chosen(b);
    if (before) { memcpy(token, before->token, sizeof token); was_recent = b->games->shelves[b->row].is_recent; }
    browser_free(b);
    b->games = games;
    b->bar = bar;
    b->follows = 1;
    for (int s = 0; s < games->count; s++) {
        float *widths = malloc(sizeof *widths * (size_t)games->shelves[s].count);
        for (int i = 0; i < games->shelves[s].count; i++) widths[i] = games->shelves[s].is_recent ? CARD_WIDTH : FIRST_WIDTH;
        b->shelves[s].widths = widths;
    }
    int column = 0;
    if (was_on_bar && browser_has_bar(b)) b->row = ROW_BAR;
    else if (*token && find(games, token, was_recent, &b->row, &column)) b->shelves[b->row].column = column;
    else b->row = games->count ? 0 : ROW_BAR;
    b->bar_button = bar_button;
    browser_set_bar(b, bar);
}

// To the next one that is there.
static void move_on_bar(browser *b, int across) {
    int to = b->bar_button;
    do to += across > 0 ? 1 : -1; while (to >= 0 && to < BAR_BUTTONS && !browser_has_button(b, to));
    if (to >= 0 && to < BAR_BUTTONS) b->bar_button = to;
}

void browser_move(browser *b, int across, int down) {
    b->follows = 1;
    int first = browser_has_bar(b) ? ROW_BAR : 0;
    if (down && b->games->count) b->row = (int)limit((float)(b->row + down), (float)first, (float)(b->games->count - 1));
    if (b->row != ROW_BAR) b->bar_button = first_button(b);
    if (!across) return;
    if (b->row == ROW_BAR) { if (browser_has_bar(b)) move_on_bar(b, across); return; }
    int *column = &b->shelves[b->row].column;
    *column = (int)limit((float)(*column + across), 0, (float)(b->games->shelves[b->row].count - 1));
}

static void follow(browser *b) {
    if (b->row <= 0) b->wanted_y = 0;
    else {
        // The title of the shelf stays in view.
        float top = top_of(b, b->row), bottom = top + shelf_height(&b->games->shelves[b->row]);
        b->wanted_y = limit(b->wanted_y, bottom + 14 - POINTS_HIGH, top - TOP);
        b->wanted_y = limit(b->wanted_y, 0, highest_y(b));
    }
    if (b->row < 0) return;
    browser_shelf *s = &b->shelves[b->row];
    float left = left_of(b, b->row, s->column), right = left + s->widths[s->column];
    s->wanted_x = limit(s->wanted_x, right + 110 - POINTS_WIDE, left - 110);
    s->wanted_x = limit(s->wanted_x, 0, highest_x(b, b->row));
}

static int approach(float *value, float wanted, float seconds) {
    float way = wanted - *value;
    if (fabsf(way) < 0.3f) { *value = wanted; return way != 0; }
    *value += way * (1 - expf(-seconds * SPEED));
    return 1;
}

int browser_step(browser *b, float seconds) {
    if (!b->games) return 0;
    if (b->follows) follow(b);
    int moves = approach(&b->y, b->wanted_y, seconds);
    for (int s = 0; s < b->games->count; s++) moves |= approach(&b->shelves[s].x, b->shelves[s].wanted_x, seconds);
    return moves;
}

static float push(float at, float size) { // from -1 to 1, 0 away from the edges
    if (at < EDGE) return at / EDGE - 1;
    if (at > size - EDGE) return 1 - (size - at) / EDGE;
    return 0;
}

void browser_point(browser *b, float x, float y, float seconds) {
    int row, column;
    b->follows = 0;
    if (browser_at(b, x, y, &row, &column)) {
        b->row = row;
        if (row == ROW_BAR) b->bar_button = column;
        else b->shelves[row].column = column;
    }
    b->wanted_y = limit(b->wanted_y + push(y, POINTS_HIGH) * EDGE_SPEED * seconds, 0, highest_y(b));
    for (int s = 0; s < b->games->count; s++) {
        float top = top_of(b, s) - b->y;
        if (y < top || y >= top + shelf_height(&b->games->shelves[s])) continue;
        float *wanted = &b->shelves[s].wanted_x;
        *wanted = limit(*wanted + push(x, POINTS_WIDE) * EDGE_SPEED * seconds, 0, highest_x(b, s));
    }
}

void browser_roll(browser *b, float lines) {
    b->follows = 0;
    b->wanted_y = limit(b->wanted_y - lines * WHEEL_STEP, 0, highest_y(b));
}

const game *browser_chosen(const browser *b) {
    if (!b->games || b->row < 0 || b->row >= b->games->count) return NULL;
    return &b->games->shelves[b->row].games[b->shelves[b->row].column];
}

void browser_set_width(browser *b, int row, int column, float width) { b->shelves[row].widths[column] = width; }

area browser_title(const browser *b, int row) {
    return (area){SHELF_MARGIN, top_of(b, row) - b->y, POINTS_WIDE - 2 * SHELF_MARGIN, TITLE_HEIGHT};
}

area browser_tile(const browser *b, int row, int column) {
    return (area){left_of(b, row, column) - b->shelves[row].x, top_of(b, row) + TITLE_HEIGHT - b->y,
                  b->shelves[row].widths[column], tile_height(&b->games->shelves[row])};
}

area browser_bar_button(const browser *b, int button) {
    // From the right: the games, and beside them the pads.
    const float width = button < BAR_PADS_HERE ? 128 : 92, right = POINTS_WIDE - SHELF_MARGIN;
    float end = button < BAR_PADS_HERE || b->bar.games < 0 ? right : right - 2 * 128 - 24;
    return (area){end - width * (float)(2 - button % 2), TOP - b->y, width, BAR_HEIGHT};
}

int browser_at(const browser *b, float x, float y, int *row, int *column) {
    for (int i = 0; i < BAR_BUTTONS; i++)
        if (browser_has_button(b, i) && area_has(browser_bar_button(b, i), x, y)) { *row = ROW_BAR; *column = i; return 1; }
    for (int s = 0; s < b->games->count; s++) {
        area first = browser_tile(b, s, 0);
        // The caption belongs to it.
        float height = first.h + (b->games->shelves[s].is_recent ? 0 : CAPTION_HEIGHT);
        if (y < first.y || y >= first.y + height) continue;
        float left = first.x;
        for (int i = 0; i < b->games->shelves[s].count; i++) {
            float width = b->shelves[s].widths[i];
            if (x >= left && x < left + width) { *row = s; *column = i; return 1; }
            left += width + TILE_GAP;
        }
        return 0;
    }
    return 0;
}
