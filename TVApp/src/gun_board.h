// The guns as the library uses them, passed from the thread that reads them.
#pragma once
#include <pthread.h>
#include "guns.h"

typedef struct {
    int is_there, is_aimed;
    float x, y;       // 0 to 1 across the screen
    uint16_t held;    // bits as in a gun's report
    uint16_t pressed; // since the last look, however short
} gun_view;

typedef struct {
    pthread_mutex_t lock;
    gun_view views[GUN_SLOTS];
} gun_board;

void gun_board_init(gun_board *b);
void gun_board_put(gun_board *b, const guns *g);
void gun_board_take(gun_board *b, gun_view out[GUN_SLOTS]);
