#include "screen.h"
#include <SDL2/SDL.h>
#include <dlfcn.h>
#include <stdio.h>

// The TV's own SDL is loaded at run time.
#define SDL_FUNCTIONS(X) \
    X(SDL_Init) X(SDL_Quit) X(SDL_SetHint) X(SDL_GetError) X(SDL_CreateWindow) X(SDL_DestroyWindow) \
    X(SDL_CreateRenderer) X(SDL_DestroyRenderer) X(SDL_SetRenderDrawColor) X(SDL_SetRenderDrawBlendMode) \
    X(SDL_RenderClear) X(SDL_RenderFillRect) X(SDL_RenderPresent) X(SDL_PollEvent)
#define DECLARE(name) static __typeof__(&name) p_##name;
SDL_FUNCTIONS(DECLARE)

enum { WEBOS_BACK_SCANCODE = 482 };
static SDL_Window *window;
static SDL_Renderer *renderer;

int screen_open(void) {
    void *lib = dlopen("libSDL2-2.0.so.0", RTLD_NOW | RTLD_GLOBAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return -1; }
#define LOAD(name) if (!(*(void **)&p_##name = dlsym(lib, #name))) { fprintf(stderr, "missing " #name "\n"); return -1; }
    SDL_FUNCTIONS(LOAD)
    p_SDL_SetHint("SDL_WEBOS_ACCESS_POLICY_KEYS_BACK", "true");
    if (p_SDL_Init(SDL_INIT_VIDEO) != 0) goto bad;
    window = p_SDL_CreateWindow("TV probe", 0, 0, 1920, 1080, SDL_WINDOW_FULLSCREEN | SDL_WINDOW_SHOWN);
    if (!window) goto bad;
    renderer = p_SDL_CreateRenderer(window, -1, SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC);
    if (!renderer) goto bad;
    p_SDL_SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_NONE);
    return 0;
bad:
    fprintf(stderr, "sdl: %s\n", p_SDL_GetError());
    return -1;
}

screen_key screen_poll(void) {
    SDL_Event e;
    while (p_SDL_PollEvent(&e)) {
        if (e.type == SDL_QUIT) return KEY_QUIT;
        if (e.type != SDL_KEYDOWN || e.key.repeat) continue;
        switch ((int)e.key.keysym.scancode) {
        case WEBOS_BACK_SCANCODE: case SDL_SCANCODE_ESCAPE: return KEY_QUIT;
        case SDL_SCANCODE_RETURN: case SDL_SCANCODE_SPACE: return KEY_PRESS;
        case SDL_SCANCODE_RIGHT: return KEY_NEXT;
        case SDL_SCANCODE_LEFT: return KEY_PREVIOUS;
        case SDL_SCANCODE_UP: return KEY_TIMESTAMPS;
        }
    }
    return KEY_NONE;
}

static void box(int x, int y, int w, int h, int r, int g, int b) {
    SDL_Rect area = {x, y, w, h};
    p_SDL_SetRenderDrawColor(renderer, (Uint8)r, (Uint8)g, (Uint8)b, 255);
    p_SDL_RenderFillRect(renderer, &area);
}

void screen_draw(int flash_on, int pressed, int test_number, int timestamps_on, int failed) {
    p_SDL_SetRenderDrawColor(renderer, 0, 0, 0, 0); // clear, so the video shows through
    p_SDL_RenderClear(renderer);
    int level = flash_on ? 255 : 0;
    box(1060, 240, 700, 600, level, level, level);
    if (pressed) box(1060, 880, 700, 120, 255, 255, 255);
    for (int i = 0; i < test_number; i++) box(160 + i * 50, 960, 30, 30, 255, 255, 255);
    if (timestamps_on) box(160, 910, 30, 30, 0, 160, 255);
    if (failed) box(0, 0, 1920, 60, 255, 0, 0);
    p_SDL_RenderPresent(renderer);
}

void screen_close(void) {
    if (renderer) p_SDL_DestroyRenderer(renderer);
    if (window) p_SDL_DestroyWindow(window);
    if (p_SDL_Quit) p_SDL_Quit();
}
