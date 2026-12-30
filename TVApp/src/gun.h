// One light gun: turns its Linux input events into the report OmniEmu's own gun driver makes
// on a Mac, so that the player there needs to know only one kind.
#pragma once
#include <stdint.h>

enum { GUN_REPORT = 11, GUN_AXIS_MAXIMUM = 4095 };

typedef struct {
    int player;          // whose key set it sends, 1 or 2: a switch on the gun says
    int low[2], high[2]; // range of the aim
    int aim[2];
    uint16_t buttons;    // GunButtonLayout in OmniEmu names them
    uint8_t keys_down[16];
    // The keys come as taps too short for a game to see, as the gun waits whether they are held.
    uint16_t fresh, tapped;
    int64_t tapped_until[16];
} gun;

typedef enum { GUN_NOTHING, GUN_MOVED, GUN_PRESSED } gun_change;

void gun_init(gun *g, int player);
gun_change gun_event(gun *g, int type, int code, int value);
int gun_hold_taps(gun *g, int64_t now_ms); // often; 1 if what is held changed
void gun_report(const gun *g, uint8_t out[GUN_REPORT]);

// Keeps the buttons from the game while a menu uses the gun, and after that until all are let go:
// the shot that chose "Play" or "Resume" is not one in the game.
typedef struct { int is_shut; } gun_gate;
void gun_gate_pass(gun_gate *gate, int menu_is_open, uint8_t report[GUN_REPORT]);
