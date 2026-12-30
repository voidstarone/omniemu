#include "paint.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { FONTS = 16, TEXTS = 256, CIRCLE = 128, TEXT_LONGEST = 4096 };
#ifndef FONT_FOLDER
#define FONT_FOLDER "/usr/share/fonts/"
#define FONT_FILES {"LG_Smart_UI-Regular.ttf", "LG_Smart_UI-SemiBold.ttf", "LG_Smart_UI-Bold.ttf"}
#endif

typedef struct { TTF_Font *font; int size; weight w; } font_entry;
typedef struct { Uint64 hash; SDL_Texture *texture; int w, h; Uint32 used; } text_entry;

static SDL_Renderer *renderer;
static font_entry fonts[FONTS];
static text_entry texts[TEXTS];
static SDL_Texture *circle, *glow; // white: sharp, and fading from the middle
static Uint32 uses;

static float pixels(float points) { return points * PIXELS_PER_POINT; }
static SDL_Rect rect(area a) {
    int x = (int)lroundf(pixels(a.x)), y = (int)lroundf(pixels(a.y));
    return (SDL_Rect){x, y, (int)lroundf(pixels(a.x + a.w)) - x, (int)lroundf(pixels(a.y + a.h)) - y};
}

static float sharp(float away) { return fminf(fmaxf(CIRCLE / 2.0f - away, 0), 1); }
static float soft(float away) {
    float near = fmaxf(1 - away / (CIRCLE / 2.0f), 0);
    return near * near * (3 - 2 * near);
}

static SDL_Texture *make_circle(float (*cover)(float away)) {
    SDL_Surface *s = sdl.CreateRGBSurfaceWithFormat(0, CIRCLE, CIRCLE, 32, SDL_PIXELFORMAT_ARGB8888);
    if (!s) return NULL;
    for (int y = 0; y < CIRCLE; y++) {
        Uint32 *line = (Uint32 *)(void *)((Uint8 *)s->pixels + y * s->pitch);
        for (int x = 0; x < CIRCLE; x++) {
            float away = hypotf((float)x + 0.5f - CIRCLE / 2.0f, (float)y + 0.5f - CIRCLE / 2.0f);
            line[x] = (Uint32)(cover(away) * 255) << 24 | 0xFFFFFF;
        }
    }
    SDL_Texture *t = sdl.CreateTextureFromSurface(renderer, s);
    sdl.FreeSurface(s);
    if (t) sdl.SetTextureBlendMode(t, SDL_BLENDMODE_BLEND);
    return t;
}

int paint_start(SDL_Renderer *r) {
    renderer = r;
    return ttf.Init() == 0 && (circle = make_circle(sharp)) && (glow = make_circle(soft)) ? 0 : -1;
}

void paint_clear(color c) {
    sdl.SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_NONE);
    sdl.SetRenderDrawColor(renderer, c.r, c.g, c.b, c.a);
    sdl.RenderClear(renderer);
    sdl.SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_BLEND);
}

void paint_box(area a, color c) {
    SDL_Rect r = rect(a);
    if (r.h == 0) r.h = 1;
    sdl.SetRenderDrawColor(renderer, c.r, c.g, c.b, c.a);
    sdl.RenderFillRect(renderer, &r);
}

void paint_round(area a, float radius, color c) {
    SDL_Rect r = rect(a);
    int corner = (int)pixels(fminf(radius, fminf(a.w, a.h) / 2));
    sdl.SetTextureColorMod(circle, c.r, c.g, c.b);
    sdl.SetTextureAlphaMod(circle, c.a);
    const int half = CIRCLE / 2;
    for (int i = 0; i < 4; i++) {
        int right = i & 1, low = i >> 1;
        SDL_Rect from = {right * half, low * half, half, half};
        SDL_Rect to = {right ? r.x + r.w - corner : r.x, low ? r.y + r.h - corner : r.y, corner, corner};
        sdl.RenderCopy(renderer, circle, &from, &to);
    }
    SDL_Rect parts[3] = {{r.x + corner, r.y, r.w - 2 * corner, r.h},
                         {r.x, r.y + corner, corner, r.h - 2 * corner},
                         {r.x + r.w - corner, r.y + corner, corner, r.h - 2 * corner}};
    sdl.SetRenderDrawColor(renderer, c.r, c.g, c.b, c.a);
    for (int i = 0; i < 3; i++) if (parts[i].w > 0 && parts[i].h > 0) sdl.RenderFillRect(renderer, &parts[i]);
}

void paint_shadow(area a, float reach, Uint8 alpha) {
    SDL_Rect r = rect((area){a.x - reach, a.y - reach, a.w + 2 * reach, a.h + 2 * reach});
    const int half = CIRCLE / 2, corner = (int)pixels(fminf(reach * 2, fminf(a.w, a.h) / 2 + reach));
    // Three by three: the corners as they are, what is between them drawn out from the middle of the picture.
    const int x[4] = {r.x, r.x + corner, r.x + r.w - corner, r.x + r.w}, y[4] = {r.y, r.y + corner, r.y + r.h - corner, r.y + r.h};
    const int from[3] = {0, half, half}, size[3] = {half, 1, half};
    sdl.SetTextureColorMod(glow, 0, 0, 0);
    sdl.SetTextureAlphaMod(glow, alpha);
    for (int i = 0; i < 9; i++) {
        int column = i % 3, row = i / 3;
        SDL_Rect part = {from[column], from[row], size[column], size[row]};
        SDL_Rect to = {x[column], y[row], x[column + 1] - x[column], y[row + 1] - y[row]};
        if (to.w > 0 && to.h > 0) sdl.RenderCopy(renderer, glow, &part, &to);
    }
}

void paint_picture(SDL_Texture *texture, area a, Uint8 alpha) {
    SDL_Rect r = rect(a);
    sdl.SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND);
    sdl.SetTextureAlphaMod(texture, alpha);
    sdl.RenderCopy(renderer, texture, NULL, &r);
}

void paint_clip(const area *a) {
    SDL_Rect r;
    if (a) r = rect(*a);
    sdl.RenderSetClipRect(renderer, a ? &r : NULL);
}

static TTF_Font *font(float points, weight w) {
    static const char *const files[WEIGHTS] = FONT_FILES;
    int size = (int)lroundf(pixels(points)), i = 0;
    for (; i < FONTS && fonts[i].font; i++) if (fonts[i].size == size && fonts[i].w == w) return fonts[i].font;
    if (i == FONTS) return fonts[0].font;
    char path[128];
    snprintf(path, sizeof path, "%s%s", FONT_FOLDER, files[w]);
    TTF_Font *f = ttf.OpenFont(path, size);
    if (!f) { fprintf(stderr, "%s: %s\n", path, sdl.GetError()); return NULL; }
    fonts[i] = (font_entry){f, size, w};
    return f;
}

static void cut(TTF_Font *f, const char *text, int width, char out[TEXT_LONGEST]) {
    snprintf(out, TEXT_LONGEST, "%s", text);
    int w = 0;
    size_t length = strlen(out);
    if (length > TEXT_LONGEST - 4) length = TEXT_LONGEST - 4;
    if (width <= 0) return;
    while (ttf.SizeUTF8(f, out, &w, NULL) == 0 && w > width && length) {
        do length--; while (length && ((unsigned char)text[length] & 0xC0) == 0x80); // whole letters only
        while (length && text[length - 1] == ' ') length--;
        snprintf(out + length, TEXT_LONGEST - length, "\xE2\x80\xA6");
    }
}

static text_entry *prepare(const char *text, float width, float size, weight w, int wraps) {
    Uint64 hash = 1469598103934665603u;
    for (const char *c = text; *c; c++) hash = (hash ^ (Uint8)*c) * 1099511628211u;
    int numbers[] = {(int)pixels(width), (int)lroundf(pixels(size)), (int)w, wraps};
    for (int i = 0; i < 4; i++) hash = (hash ^ (Uint64)(unsigned)numbers[i]) * 1099511628211u;
    text_entry *oldest = &texts[0];
    for (int i = 0; i < TEXTS; i++) {
        if (texts[i].texture && texts[i].hash == hash) { texts[i].used = ++uses; return &texts[i]; }
        if (texts[i].used < oldest->used) oldest = &texts[i];
    }
    TTF_Font *f = *text ? font(size, w) : NULL;
    if (!f) return NULL;
    char line[TEXT_LONGEST];
    if (!wraps) cut(f, text, numbers[0], line);
    const SDL_Color white = {255, 255, 255, 255};
    SDL_Surface *s = wraps ? ttf.RenderUTF8_Blended_Wrapped(f, text, white, (Uint32)numbers[0]) : ttf.RenderUTF8_Blended(f, line, white);
    if (!s) return NULL;
    if (oldest->texture) sdl.DestroyTexture(oldest->texture);
    *oldest = (text_entry){hash, sdl.CreateTextureFromSurface(renderer, s), s->w, s->h, ++uses};
    sdl.FreeSurface(s);
    return oldest->texture ? oldest : NULL;
}

static void put(const text_entry *t, float x, float y, color c) {
    SDL_Rect to = {(int)lroundf(pixels(x)), (int)lroundf(pixels(y)), t->w, t->h};
    sdl.SetTextureColorMod(t->texture, c.r, c.g, c.b);
    sdl.SetTextureAlphaMod(t->texture, c.a);
    sdl.RenderCopy(renderer, t->texture, NULL, &to);
}

float paint_text(const char *text, float x, float y, float width, float size, weight w, color c) {
    const text_entry *t = prepare(text, width, size, w, 0);
    if (!t) return 0;
    put(t, x, y, c);
    return (float)t->w / PIXELS_PER_POINT;
}

void paint_text_centred(const char *text, area in, float size, weight w, color c) {
    const text_entry *t = prepare(text, in.w, size, w, 0);
    if (t) put(t, in.x + (in.w - (float)t->w / PIXELS_PER_POINT) / 2, in.y + (in.h - (float)t->h / PIXELS_PER_POINT) / 2, c);
}

float paint_paragraph(const char *text, float x, float y, float width, float size, color c) {
    const text_entry *t = prepare(text, width, size, REGULAR, 1);
    if (!t) return 0;
    put(t, x, y, c);
    return (float)t->h / PIXELS_PER_POINT;
}
