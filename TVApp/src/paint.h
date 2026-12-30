// Draws text, boxes and pictures. Lengths are in points, see browser.h.
#pragma once
#include "browser.h"
#include "sdl.h"

typedef struct { Uint8 r, g, b, a; } color;
typedef enum { REGULAR, SEMIBOLD, BOLD, WEIGHTS } weight;

int paint_start(SDL_Renderer *renderer); // 0 on success
void paint_clear(color c);
void paint_box(area a, color c);
void paint_round(area a, float radius, color c);
void paint_shadow(area a, float reach, Uint8 alpha); // of a box, soft over `reach`
void paint_picture(SDL_Texture *texture, area a, Uint8 alpha);
void paint_clip(const area *a); // NULL for everywhere
// Cut off with an ellipsis at `width` (0: never). Returns how wide it is.
float paint_text(const char *text, float x, float y, float width, float size, weight w, color c);
void paint_text_centred(const char *text, area in, float size, weight w, color c);
// Over several lines; returns how high it is.
float paint_paragraph(const char *text, float x, float y, float width, float size, color c);
