// Draws boxes with OpenGL ES: the TV's SDL cannot draw pictures in perspective.
// Leaves OpenGL as it was, as SDL remembers what it set.
#pragma once
#include "box.h"
#include "sdl.h"

int box_paint_start(SDL_Renderer *renderer); // 0 on success; the app also works without
// Premultiplied, in RGBA order. NULL for a side that is not needed. The box before it goes.
// Returns 0 on success.
int box_paint_load(SDL_Surface *const sides[BOX_SIDES]);
void box_paint_unload(void);
void box_paint(const box_quad *quads, int count, float shade);
