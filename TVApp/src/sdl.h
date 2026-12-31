// The TV's own SDL with its font and picture libraries, loaded at run time.
#pragma once
#include <SDL2/SDL.h>

#define SDL_FUNCTIONS(X) \
    X(Init) X(Quit) X(SetHint) X(GetError) X(CreateWindow) X(DestroyWindow) X(CreateRenderer) X(DestroyRenderer) \
    X(SetRenderDrawColor) X(SetRenderDrawBlendMode) X(RenderClear) X(RenderFillRect) X(RenderPresent) X(RenderCopy) \
    X(RenderSetClipRect) X(CreateTextureFromSurface) X(DestroyTexture) X(SetTextureAlphaMod) X(SetTextureColorMod) \
    X(SetTextureBlendMode) X(CreateRGBSurfaceWithFormat) X(ConvertSurfaceFormat) X(FreeSurface) X(RWFromConstMem) \
    X(WaitEventTimeout) X(PollEvent) X(GetTicks) X(ShowCursor) \
    X(RenderFlush) X(GL_GetProcAddress) \
    X(OpenAudioDevice) X(PauseAudioDevice) X(CloseAudioDevice) X(GetCurrentAudioDriver)

// Its part for gamepads, which the app does without if need be.
#define SDL_PAD_FUNCTIONS(X) \
    X(InitSubSystem) X(GameControllerOpen) X(GameControllerClose) X(GameControllerName) X(GameControllerGetVendor) \
    X(GameControllerGetType) X(GameControllerGetButton) X(GameControllerGetAxis) X(GameControllerRumble) \
    X(GameControllerGetJoystick) X(JoystickInstanceID) X(JoystickGetDeviceVendor)

#define SDL_FIELD(name) __typeof__(&SDL_##name) name;
typedef struct { SDL_FUNCTIONS(SDL_FIELD) } sdl_functions;
extern sdl_functions sdl;
typedef struct { SDL_PAD_FUNCTIONS(SDL_FIELD) } sdl_pad_functions;
extern sdl_pad_functions sdl_pad;

// SDL_ttf and SDL_image, as far as the app uses them.
typedef struct TTF_Font TTF_Font;
typedef struct {
    int (*Init)(void);
    TTF_Font *(*OpenFont)(const char *file, int size);
    int (*SizeUTF8)(TTF_Font *font, const char *text, int *w, int *h);
    SDL_Surface *(*RenderUTF8_Blended)(TTF_Font *font, const char *text, SDL_Color color);
    SDL_Surface *(*RenderUTF8_Blended_Wrapped)(TTF_Font *font, const char *text, SDL_Color color, Uint32 width);
} ttf_functions;
extern ttf_functions ttf;

extern SDL_Surface *(*img_load)(SDL_RWops *from, int frees);

int sdl_load(void); // 0 on success
int sdl_pad_load(void); // after that; 1 on success
void sdl_show_pointer(int shows); // the TV's own
