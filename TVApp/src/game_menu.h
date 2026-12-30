// The menu over a running game: save states, settings such as the picture and who plays with what, what the guns'
// buttons do, and the way out.
// The game waits while it is open.
#pragma once
#include "input.h"
#include "library.h"
#include "view.h"

typedef enum { MENU_NOTHING, MENU_EXITS_GAME } menu_choice;
typedef enum { MENU_MAIN, MENU_STATES, MENU_ASKS_TO_LOAD, MENU_SETTINGS, MENU_CHOICES, MENU_BUTTONS, MENU_TAKES_BUTTON, MENU_WAITS, MENU_SAYS } menu_screen;

// What the Mac last said about the game; `number` counts its answers, `options` is NULL if it had none.
typedef struct { const game_options *options; int number; } menu_answer;

typedef struct {
    int is_open;
    menu_screen screen;
    char title[256], text[256];
    dialog dialog;
    char labels[DIALOG_BUTTONS][160];
    struct { int what, which; } does[DIALOG_BUTTONS]; // for each button of the dialog
    int page;            // of a list too long for one
    int state, input, setting; // the chosen ones
    int slot;            // the gun whose buttons are shown, from 1
    int is_let_go;       // of the shot that chose what to change
    int asked_at;        // the answer's number when the Mac was asked
    int closes_after;    // the answer
    char wish[128];      // to ask the Mac; take it and empty it
    int wish_posts;
} game_menu;

void game_menu_close(game_menu *m);
// `title`: of the game, may be empty. Opens and closes with the remote only: the guns belong to the game.
menu_choice game_menu_step(game_menu *m, const input *in, const char *title, menu_answer answer);
