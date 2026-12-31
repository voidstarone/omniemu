#include "sdl.h"
#include <dlfcn.h>
#include <stdio.h>

sdl_functions sdl;
sdl_pad_functions sdl_pad;
ttf_functions ttf;
SDL_Surface *(*img_load)(SDL_RWops *from, int frees);

#ifndef SDL_LIBRARY
#define SDL_LIBRARY "libSDL2-2.0.so.0"
#define TTF_LIBRARY "libSDL2_ttf-2.0.so.0"
#define IMG_LIBRARY "libSDL2_image-2.0.so.0"
#endif

static void *library(const char *name) {
    void *l = dlopen(name, RTLD_NOW | RTLD_GLOBAL);
    if (!l) fprintf(stderr, "%s\n", dlerror());
    return l;
}

static int find(void *library, const char *name, void *out) {
    if ((*(void **)out = dlsym(library, name))) return 1;
    fprintf(stderr, "missing %s\n", name);
    return 0;
}

static SDL_bool (*set_tv_pointer)(SDL_bool shows); // only the TV's SDL has it

void sdl_show_pointer(int shows) {
    sdl.ShowCursor(shows ? SDL_ENABLE : SDL_DISABLE);
    if (set_tv_pointer) set_tv_pointer(shows ? SDL_TRUE : SDL_FALSE);
}

int sdl_pad_load(void) {
    void *core = library(SDL_LIBRARY);
    if (!core) return 0;
#define LOAD_PAD(name) if (!find(core, "SDL_" #name, &sdl_pad.name)) return 0;
    SDL_PAD_FUNCTIONS(LOAD_PAD)
    return 1;
}

int sdl_load(void) {
    void *core = library(SDL_LIBRARY), *fonts = library(TTF_LIBRARY), *pictures = library(IMG_LIBRARY);
    if (!core || !fonts || !pictures) return -1;
#define LOAD(name) if (!find(core, "SDL_" #name, &sdl.name)) return -1;
    SDL_FUNCTIONS(LOAD)
    *(void **)&set_tv_pointer = dlsym(core, "SDL_webOSCursorVisibility");
#define LOAD_FONT(name) if (!find(fonts, "TTF_" #name, &ttf.name)) return -1;
    LOAD_FONT(Init) LOAD_FONT(OpenFont) LOAD_FONT(SizeUTF8) LOAD_FONT(RenderUTF8_Blended) LOAD_FONT(RenderUTF8_Blended_Wrapped)
    return find(pictures, "IMG_Load_RW", &img_load) ? 0 : -1;
}
