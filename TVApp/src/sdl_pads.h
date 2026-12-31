// The gamepads the TV itself knows, over USB or Bluetooth: SDL does not tell which, and nobody needs to know.
// Belongs to the thread that waits for SDL's events.
#pragma once
#include "pad_board.h"
#include "pads.h"
#include "sdl.h"

typedef struct {
    pad_board *board;
    struct { SDL_GameController *controller; int id; uint8_t strength; Uint32 shaken_at; } open[PAD_SLOTS];
    pad_presses pressed; // for the library and the menu; not taken yet
} sdl_pads;

void sdl_pads_start(sdl_pads *p, pad_board *board); // without SDL's part for gamepads there are none
void sdl_pads_event(sdl_pads *p, const SDL_Event *e);
pad_presses sdl_pads_take(sdl_pads *p);
void sdl_pads_shake(sdl_pads *p); // as the board has it; call it often
