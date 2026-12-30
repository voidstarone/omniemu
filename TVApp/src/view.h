// The screens of the library. They look like OmniEmu's Home view in its dark colours.
#pragma once
#include "browser.h"
#include "gun_board.h"
#include "turn.h"

enum { DIALOG_BUTTONS = 9 };

// A question or a message over everything else.
typedef struct {
    const char *title, *text;
    const char *buttons[DIALOG_BUTTONS];
    int count, chosen;
    int is_list; // one below the other
} dialog;

enum { COVER_CHOSEN = -1 }; // instead of a play button

// The page of one game. Its cover flies there from the shelf, turning until its spine shows.
typedef struct {
    char token[TOKEN_SIZE], title[256];
    int is_open;
    float shown;       // 0 on the shelf, 1 on the page
    area from;
    float scroll, wanted_scroll, scroll_most;
    int chosen;        // of the play buttons, or COVER_CHOSEN
    int has_box, was_open;
    box_turn turn;
    int is_zoomed;     // the cover is in the middle, over the page
    spring zoom;       // 0 on the page, 1 there
    area cover;        // where it was drawn, before it is turned
    const game_page *details; // NULL until they are there
} page_view;

int view_step(page_view *page, float seconds); // 1 while anything moves
void view_background(void);
void view_game(void);    // nothing, so that the video shows
void view_silence(void); // the same with a bar: nothing comes from the Mac
void view_shelves(browser *b, const char *hidden_token);
void view_page(page_view *page);
area view_cover_on(const browser *b); // the cover of the chosen game, where a page starts
int view_play_buttons(const page_view *page); // how many there are
int view_play_button_at(const page_view *page, float x, float y); // or -1
void view_zoom(page_view *page, int is_zoomed);
void view_dialog(const dialog *d);
int view_dialog_at(const dialog *d, float x, float y); // a button, or -1
void view_guns(const gun_view guns[GUN_SLOTS]);
