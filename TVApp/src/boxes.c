#include "boxes.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "box_paint.h"
#include "http.h"
#include "sdl.h"

static const char *const NAMES[BOX_SIDES] = {"front", "back", "spine", "right", "top", "bottom", "corner"};

typedef struct {
    char token[TOKEN_SIZE];
    box_shape shape;
    SDL_Surface *sides[BOX_SIDES];
} box;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake = PTHREAD_COND_INITIALIZER;
static pthread_t thread;
static int runs;
static mac_link *mac_from;
static char wanted[TOKEN_SIZE], tried[TOKEN_SIZE]; // with the lock held
static int wanted_height;
static box fresh; // the same; its token is empty when there is none
static box shown; // the main thread's; only its shape is left of it

static void drop_sides(box *b) {
    for (int i = 0; i < BOX_SIDES; i++) { sdl.FreeSurface(b->sides[i]); b->sides[i] = NULL; }
}

// Or its transparent places would bleed dark into the edges.
static void premultiply(SDL_Surface *s) {
    for (int y = 0; y < s->h; y++) {
        Uint8 *p = (Uint8 *)s->pixels + y * s->pitch;
        for (int x = 0; x < s->w; x++, p += 4) for (int i = 0; i < 3; i++) p[i] = (Uint8)((p[i] * p[3] + 127) / 255);
    }
}

static http_answer ask(const char *path) {
    struct in_addr address;
    char key[KEY_SIZE];
    return link_who(mac_from, &address, key) ? http_ask(address, key, "GET", path) : (http_answer){0};
}

static SDL_Surface *load_side(const char *token, const char *name, int height) {
    char path[128];
    snprintf(path, sizeof path, "/box/%s/%s?height=%d&scale=%.2f", token, name, height, (double)PIXELS_PER_POINT);
    http_answer a = ask(path);
    SDL_RWops *from = a.status == 200 ? sdl.RWFromConstMem(a.body, (int)a.size) : NULL;
    SDL_Surface *raw = from ? img_load(from, 1) : NULL;
    SDL_Surface *s = raw ? sdl.ConvertSurfaceFormat(raw, SDL_PIXELFORMAT_RGBA32, 0) : NULL;
    sdl.FreeSurface(raw);
    free(a.body);
    if (s) premultiply(s);
    return s;
}

static int is_wanted(const char *token) {
    pthread_mutex_lock(&lock);
    int is = runs && strcmp(token, wanted) == 0;
    pthread_mutex_unlock(&lock);
    return is;
}

static int read_shape(char *text, box_shape *out) {
    return text && sscanf(text, "box\t%f\t%f\t%f\t%f", &out->width, &out->depth, &out->corner, &out->shade) == 4 && out->width > 0;
}

// Returns 0 when it is not whole.
static int load(box *b, int height) {
    char path[64];
    snprintf(path, sizeof path, "/box/%s", b->token);
    http_answer a = ask(path);
    int has_shape = a.status == 200 && read_shape(a.body, &b->shape);
    free(a.body);
    if (!has_shape) return 0;
    for (int i = 0; i < BOX_SIDES; i++) {
        if (i == BOX_CORNER && b->shape.corner <= 0) continue;
        if (!is_wanted(b->token) || !(b->sides[i] = load_side(b->token, NAMES[i], height))) return 0;
    }
    return 1;
}

static void *work(void *unused) {
    (void)unused;
    pthread_mutex_lock(&lock);
    while (runs) {
        if (!wanted[0] || strcmp(wanted, tried) == 0) { pthread_cond_wait(&wake, &lock); continue; }
        box b = {0};
        memcpy(b.token, wanted, sizeof b.token);
        memcpy(tried, wanted, sizeof tried);
        int height = wanted_height;
        pthread_mutex_unlock(&lock);
        int is_whole = load(&b, height);
        pthread_mutex_lock(&lock);
        if (is_whole && strcmp(b.token, wanted) == 0) { drop_sides(&fresh); fresh = b; }
        else drop_sides(&b);
    }
    pthread_mutex_unlock(&lock);
    return NULL;
}

int boxes_start(mac_link *mac) {
    mac_from = mac;
    runs = 1;
    return pthread_create(&thread, NULL, work, NULL) == 0 ? 0 : -1;
}

void boxes_stop(void) {
    pthread_mutex_lock(&lock);
    runs = 0;
    pthread_cond_signal(&wake);
    pthread_mutex_unlock(&lock);
    pthread_join(thread, NULL);
    drop_sides(&fresh);
    box_paint_unload();
}

const box_shape *boxes_get(const char *token, int height) {
    if (strcmp(shown.token, token) == 0) return &shown.shape;
    pthread_mutex_lock(&lock);
    if (strcmp(wanted, token) != 0) {
        snprintf(wanted, sizeof wanted, "%s", token);
        wanted_height = height;
        pthread_cond_signal(&wake);
    }
    pthread_mutex_unlock(&lock);
    return NULL;
}

void boxes_let_go(void) {
    if (shown.token[0]) box_paint_unload();
    shown = (box){0};
    pthread_mutex_lock(&lock);
    wanted[0] = tried[0] = 0; // asked for again the next time
    drop_sides(&fresh);
    fresh = (box){0};
    pthread_mutex_unlock(&lock);
}

int boxes_update(void) {
    pthread_mutex_lock(&lock);
    box b = fresh;
    fresh = (box){0};
    pthread_mutex_unlock(&lock);
    if (!b.token[0]) return 0;
    int is_ready = box_paint_load(b.sides) == 0;
    drop_sides(&b);
    if (is_ready) shown = b;
    return is_ready;
}
