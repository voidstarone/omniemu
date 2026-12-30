// Pictures from the Mac, fetched and unpacked on other threads. The ones asked for last come first;
// those not shown for longest make room.
#pragma once
#include "link.h"
#include "sdl.h"

typedef struct { SDL_Texture *texture; int w, h; } picture;

int pictures_start(SDL_Renderer *renderer, mac_link *mac); // 0 on success
void pictures_stop(void);
// Call it for as long as the picture is on screen. Its texture is NULL until it is there.
picture pictures_get(const char *path);
int pictures_update(void); // once a frame; 1 if something new came
void pictures_renew(void);  // the library changed: they are fetched again, and stay until then
