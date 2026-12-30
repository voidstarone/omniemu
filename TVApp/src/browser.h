// Where everything on the shelves is, and which game is chosen. Nothing here draws.
// Lengths are in points, as in OmniEmu's Home view; the TV is POINTS_WIDE of them wide.
#pragma once
#include "library.h"

#define PIXELS_PER_POINT 1.75f
#define POINTS_WIDE (1920 / PIXELS_PER_POINT)
#define POINTS_HIGH (1080 / PIXELS_PER_POINT)
#define COVER_HEIGHT 170.0f
#define CARD_WIDTH 252.0f
#define CARD_HEIGHT 140.0f
#define SHELF_MARGIN 32.0f

typedef struct { float x, y, w, h; } area;
int area_has(area a, float x, float y);

// The bar on top chooses between all games and gun games, and where the Mac's pads play.
enum { ROW_BAR = -1 };
typedef enum { BAR_ALL_GAMES, BAR_GUN_GAMES, BAR_PADS_HERE, BAR_PADS_ON_MAC, BAR_BUTTONS } bar_button;
// The button in force of each pair, or -1 to leave the pair out.
typedef struct { int games, pads; } bar_state;

typedef struct {
    float *widths; // of its covers
    int column;    // chosen last
    float x, wanted_x;
} browser_shelf;

typedef struct {
    const library *games;
    browser_shelf shelves[SHELVES_MOST];
    bar_state bar;
    int bar_button; // the chosen one
    int row;
    float y, wanted_y;
    int follows; // the view goes where the choice is; not while a pointer is used
} browser;

// Keeps the choice where it can.
void browser_show(browser *b, const library *games, bar_state bar);
void browser_set_bar(browser *b, bar_state bar);
int browser_has_bar(const browser *b);
int browser_has_button(const browser *b, int button);
void browser_free(browser *b);
void browser_move(browser *b, int across, int down);
int browser_step(browser *b, float seconds);                         // 1 while anything moves
void browser_point(browser *b, float x, float y, float seconds);     // choose there; scroll at the edges
void browser_roll(browser *b, float lines);                          // the remote's wheel
const game *browser_chosen(const browser *b);
void browser_set_width(browser *b, int row, int column, float width);

area browser_title(const browser *b, int row);
area browser_tile(const browser *b, int row, int column); // of the cover or card alone
area browser_bar_button(const browser *b, int button);
int browser_at(const browser *b, float x, float y, int *row, int *column);
