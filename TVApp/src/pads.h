// The Mac's pads as the TV hears of them, see TVPads.swift in OmniEmu.
#pragma once
#include "input.h"

typedef enum { PADS_UNKNOWN, PADS_ON_TV, PADS_ON_MAC } pad_place; // unknown also when the Mac is too old to tell
typedef enum { PAD_UP, PAD_DOWN, PAD_LEFT, PAD_RIGHT, PAD_OK, PAD_BACK, PAD_MENU } pad_press;

enum { PRESSES_MOST = 16 };
typedef struct { pad_press all[PRESSES_MOST]; int count; } pad_presses;

const char *pad_place_word(pad_place place); // as the Mac calls it
pad_place pad_news_parse(char *text, pad_presses *pressed, int *lends); // adds what was pressed

typedef enum {
    PADS_DO_ALL,
    PADS_STAY,       // a pad could not open the app again, so Back does not leave it
    PADS_OPEN_MENU,  // and nothing else: the game on the Mac has the rest already
} pad_reach;

// Presses the remote's buttons.
void pads_use(const pad_presses *pressed, pad_reach reach, input *in);
