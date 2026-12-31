// What the user does, whether with the remote's buttons, its pointer or a light gun.
#pragma once
#include <SDL2/SDL.h>
#include "gun_board.h"

typedef struct {
    int leaves;          // the TV closes the app
    int front;           // 1: it is in front, -1: no more, 0: no news
    int across, down;    // steps with the arrows
    int ok, back;
    int remote_back;     // the same, but not from a gun
    int remote_ok, remote_across;
    int menu;            // the remote's Guide button
    int has_pointer;     // it moved or clicked, or a gun aims
    float x, y;          // in points
    int clicked;
    int let_go;          // of the button that clicked
    float drag_x, drag_y; // how far the pointer went with it down
    float roll;          // of the wheel
    int guns;            // how many there are
    gun_view gun[GUN_SLOTS];
} input;

// Hears of every event of SDL's, too.
typedef struct { void (*on_event)(void *context, const SDL_Event *e); void *context; } event_listener;

void input_wait(gun_board *board, int wait_ms, event_listener also, input *out);
