// The app's window: a layer above the video.
#pragma once
#include "sdl.h"

SDL_Renderer *screen_open(void); // NULL when it fails
void screen_show(void);          // what was drawn, in step with the TV
void screen_close(void);
