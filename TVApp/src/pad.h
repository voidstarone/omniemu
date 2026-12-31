// A gamepad connected to the TV, whichever way: what it does, as OmniEmu on the Mac hears of it.
// Sources/LibretroPlayerLib/StreamedPad.swift is the other end; change both together.
#pragma once
#include <stdint.h>

enum { PAD_REPORT = 14 }; // the slot, then the rest as below

typedef enum { PAD_STANDARD, PAD_DUALSHOCK4, PAD_DUALSENSE, PAD_GAMECUBE } pad_model;

// Bits by place, as libretro has them: B is the lowest of the four, A the right one.
typedef enum { PAD_B, PAD_Y, PAD_SELECT, PAD_START, PAD_DPAD_UP, PAD_DPAD_DOWN, PAD_DPAD_LEFT, PAD_DPAD_RIGHT,
               PAD_A, PAD_X, PAD_L, PAD_R, PAD_L2, PAD_R2, PAD_L3, PAD_R3 } pad_button;

typedef struct {
    pad_model model;
    uint16_t buttons;
    int16_t sticks[4];   // left x and y, right x and y; right and up are positive
    uint8_t triggers[2];
} pad_state;

void pad_report(const pad_state *s, int slot, uint8_t out[PAD_REPORT]); // slots count from 1

// Keeps the buttons from the game while a menu uses the pad, and after that until all are let go.
typedef struct { int is_shut; } pad_gate;
void pad_gate_pass(pad_gate *gate, int menu_is_open, pad_state *s);
