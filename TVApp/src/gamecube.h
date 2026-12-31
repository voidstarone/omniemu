// GameCube controllers on Nintendo's USB adapter, which Linux does not know as gamepads. On a thread of its own.
#pragma once
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include "pad_board.h"

enum { GAMECUBE_SOCKETS = 4, GAMECUBE_REPORT = 37, GAMECUBE_AXES = 6 };

// Sticks and triggers as they were when the pad was plugged in, which differs from pad to pad.
typedef struct { int is_there; uint8_t axes[GAMECUBE_AXES]; } gamecube_rest;

// Returns 1 if a pad is in the socket. `rest` has to stay from one report to the next.
int gamecube_read(const uint8_t report[GAMECUBE_REPORT], int socket, gamecube_rest *rest, pad_state *out);

enum { GAMECUBE_SHAKE = 1 + GAMECUBE_SOCKETS };

// What turns the motors, which only turn or rest. Returns 1 if it is not what `out` held before.
int gamecube_shake(const uint8_t strengths[GAMECUBE_SOCKETS], uint8_t out[GAMECUBE_SHAKE]);

typedef struct {
    pthread_t thread;
    atomic_int runs;
    pad_board *board;
} gamecube;

int gamecube_start(gamecube *g, pad_board *board); // 0 on success
void gamecube_stop(gamecube *g);
