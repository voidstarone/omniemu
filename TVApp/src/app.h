// What the library does: which screen is shown and what the user's steps lead to.
#pragma once
#include "gun_choice.h"
#include "input.h"
#include "link.h"
#include "pad_link.h"
#include "view.h"

typedef enum { ASKS_NOTHING, ASKS_MAC, ASKS_GUNS, SAYS_WAIT, SAYS_REFUSED, SAYS_STARTING, SAYS_FAILED, SAYS_SPENT } app_dialog;

typedef struct {
    mac_link *mac;
    pad_link *pads;
    pad_place pad_place; // as the bar shows it
    link_news news;
    library *all, *guns_only; // the second only while it is shown
    browser shelves;
    page_view page;
    game_page details;
    int holds_cover;   // with the pointer or a gun
    float held_way;    // how far it was turned since
    gun_choice guns;
    app_dialog shows;
    dialog dialog;
    char text[512];
    int is_starting, is_failed;
    int was_played, is_billed; // until the game's end is known, and until OK
    uint32_t started_at, searching_since;
    float x, y; // of the pointer
    uint32_t pointer_until;
    int leaves;
} app;

void app_start(app *a, mac_link *mac, pad_link *pads);
int app_is_at_home(const app *a); // Back would leave the app
int app_step(app *a, const input *in, uint32_t now, float seconds); // 1 while something moves
void app_draw(app *a);
void app_game_began(app *a);
void app_game_failed(app *a, const char *reason);
void app_end(app *a);
