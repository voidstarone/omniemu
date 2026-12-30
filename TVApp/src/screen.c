#include "screen.h"
#include <stdio.h>

static SDL_Window *window;
static SDL_Renderer *renderer;

SDL_Renderer *screen_open(void) {
    sdl.SetHint("SDL_WEBOS_ACCESS_POLICY_KEYS_BACK", "true");
    sdl.SetHint("SDL_WEBOS_CURSOR_SLEEP_TIME", "3000"); // milliseconds the remote's pointer stays; five minutes unless told
    sdl.SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "linear");
    if (sdl.Init(SDL_INIT_VIDEO) == 0 &&
        (window = sdl.CreateWindow("OmniEmu", 0, 0, 1920, 1080, SDL_WINDOW_FULLSCREEN | SDL_WINDOW_SHOWN)) &&
        (renderer = sdl.CreateRenderer(window, -1, SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC))) return renderer;
    fprintf(stderr, "screen: %s\n", sdl.GetError());
    return NULL;
}

void screen_show(void) { sdl.RenderPresent(renderer); }

void screen_close(void) {
    if (renderer) sdl.DestroyRenderer(renderer);
    if (window) sdl.DestroyWindow(window);
    sdl.Quit();
}
