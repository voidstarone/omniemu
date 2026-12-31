// The gamepads connected to the TV. Whoever reads some puts them here, and the receiver takes them from here to the
// Mac; neither knows of the other.
#pragma once
#include <pthread.h>
#include "pad.h"

enum { PAD_SLOTS = 8 };

typedef struct {
    int is_there;
    int owner;         // which pad it is, as its reader calls it
    pad_state state;
    uint16_t pressed;  // since it was last taken, however short
    int has_changed;
} pad_slot;

typedef struct {
    pthread_mutex_t lock;
    int wake[2]; // a pipe that can be read when something changed
    pad_slot slots[PAD_SLOTS];
    uint8_t shakes[PAD_SLOTS]; // how strongly each is to shake
    int has_shakes;            // the game uses the motors
} pad_board;

int pad_board_init(pad_board *b); // 0 on success
void pad_board_put(pad_board *b, int owner, const pad_state *s); // the pad gets a slot the first time
void pad_board_remove(pad_board *b, int owner);
// Buttons let go before they were seen are still held in this one; the next has them let go.
void pad_board_take(pad_board *b, pad_slot out[PAD_SLOTS]);
void pad_board_look(pad_board *b, pad_slot out[PAD_SLOTS]); // as they are now, and takes nothing

// The other way round: the receiver puts here what the game does to the motors, and the readers ask for their pads.
void pad_board_shake(pad_board *b, const uint8_t strengths[PAD_SLOTS]);
void pad_board_rest(pad_board *b); // all motors
uint8_t pad_board_strength(pad_board *b, int owner);
int pad_board_has_shakes(pad_board *b);
