#include "pictures.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "http.h"

enum { ENTRIES = 512, THREADS = 6, UPLOADS_AT_ONCE = 2, MOST_BYTES = 150 << 20, FORGOTTEN_AFTER = 30, RETRY_MS = 5000 };
typedef enum { EMPTY, WANTED, LOADING, LOADED, SHOWN, MISSING, FAILED } entry_state;

typedef struct {
    char path[96];
    entry_state state;
    picture shown;
    SDL_Surface *surface;
    Uint32 frame;     // seen last
    Uint32 failed_at;
    int is_old;       // to be fetched again when next seen
} entry;

static entry entries[ENTRIES];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake = PTHREAD_COND_INITIALIZER;
static pthread_t threads[THREADS];
static int runs;
static Uint32 frame = 1;
static SDL_Renderer *renderer;
static mac_link *mac_from;

static SDL_Surface *unpack(const http_answer *a) {
    SDL_RWops *from = sdl.RWFromConstMem(a->body, (int)a->size);
    SDL_Surface *raw = from ? img_load(from, 1) : NULL;
    if (!raw) return NULL;
    SDL_Surface *s = sdl.ConvertSurfaceFormat(raw, SDL_PIXELFORMAT_ARGB8888, 0); // here, not while drawing
    sdl.FreeSurface(raw);
    return s;
}

static void *work(void *unused) {
    (void)unused;
    pthread_mutex_lock(&lock);
    while (runs) {
        entry *next = NULL;
        for (int i = 0; i < ENTRIES; i++) {
            if (entries[i].state != WANTED) continue;
            // Scrolled past.
            if (frame - entries[i].frame > FORGOTTEN_AFTER) { entries[i].state = entries[i].shown.texture ? SHOWN : EMPTY; entries[i].is_old = 1; continue; }
            if (!next || entries[i].frame > next->frame) next = &entries[i];
        }
        struct in_addr address;
        char key[KEY_SIZE], path[96];
        if (!next || !link_who(mac_from, &address, key)) { pthread_cond_wait(&wake, &lock); continue; }
        next->state = LOADING;
        next->is_old = 0;
        memcpy(path, next->path, sizeof path);
        pthread_mutex_unlock(&lock);
        http_answer a = http_ask(address, key, "GET", path);
        SDL_Surface *surface = a.status == 200 ? unpack(&a) : NULL;
        free(a.body);
        pthread_mutex_lock(&lock);
        next->surface = surface;
        next->state = surface ? LOADED : a.status == 404 ? MISSING : FAILED;
        next->failed_at = sdl.GetTicks();
    }
    pthread_mutex_unlock(&lock);
    return NULL;
}

int pictures_start(SDL_Renderer *r, mac_link *mac) {
    renderer = r;
    mac_from = mac;
    runs = 1;
    for (int i = 0; i < THREADS; i++) if (pthread_create(&threads[i], NULL, work, NULL) != 0) return -1;
    return 0;
}

static void drop(entry *e) {
    if (e->shown.texture) sdl.DestroyTexture(e->shown.texture);
    if (e->surface) sdl.FreeSurface(e->surface);
    memset(e, 0, sizeof *e);
}

void pictures_stop(void) {
    pthread_mutex_lock(&lock);
    runs = 0;
    pthread_cond_broadcast(&wake);
    pthread_mutex_unlock(&lock);
    for (int i = 0; i < THREADS; i++) pthread_join(threads[i], NULL);
    for (int i = 0; i < ENTRIES; i++) drop(&entries[i]);
}

void pictures_renew(void) {
    pthread_mutex_lock(&lock);
    for (int i = 0; i < ENTRIES; i++) entries[i].is_old = entries[i].state != EMPTY;
    pthread_mutex_unlock(&lock);
}

static entry *place(void) {
    entry *oldest = NULL;
    for (int i = 0; i < ENTRIES; i++) {
        if (entries[i].state == EMPTY) return &entries[i];
        if (entries[i].state != LOADING && entries[i].frame != frame && (!oldest || entries[i].frame < oldest->frame)) oldest = &entries[i];
    }
    return oldest;
}

picture pictures_get(const char *path) {
    pthread_mutex_lock(&lock);
    entry *e = NULL;
    for (int i = 0; i < ENTRIES && !e; i++) if (entries[i].state != EMPTY && strcmp(entries[i].path, path) == 0) e = &entries[i];
    int is_new = !e;
    if (!e && (e = place())) {
        drop(e);
        snprintf(e->path, sizeof e->path, "%s", path);
        e->state = WANTED;
    }
    picture p = {0};
    if (e) {
        e->frame = frame;
        int is_settled = e->state == SHOWN || e->state == MISSING || e->state == FAILED;
        if ((e->is_old && is_settled) || (e->state == FAILED && sdl.GetTicks() - e->failed_at > RETRY_MS)) {
            e->state = WANTED;
            is_new = 1;
        }
        if (is_new) pthread_cond_signal(&wake);
        p = e->shown;
    }
    pthread_mutex_unlock(&lock);
    return p;
}

int pictures_update(void) {
    int uploads = 0;
    pthread_mutex_lock(&lock);
    frame++;
    size_t bytes = 0;
    for (int i = 0; i < ENTRIES; i++) {
        entry *e = &entries[i];
        if (e->state == LOADED && uploads < UPLOADS_AT_ONCE) {
            if (e->shown.texture) sdl.DestroyTexture(e->shown.texture);
            e->shown = (picture){sdl.CreateTextureFromSurface(renderer, e->surface), e->surface->w, e->surface->h};
            sdl.FreeSurface(e->surface);
            e->surface = NULL;
            e->state = SHOWN;
            uploads++;
        }
        bytes += (size_t)e->shown.w * (size_t)e->shown.h * 4;
    }
    while (bytes > MOST_BYTES) {
        entry *oldest = NULL;
        for (int i = 0; i < ENTRIES; i++)
            if (entries[i].state == SHOWN && frame - entries[i].frame > 2 && (!oldest || entries[i].frame < oldest->frame)) oldest = &entries[i];
        if (!oldest) break;
        bytes -= (size_t)oldest->shown.w * (size_t)oldest->shown.h * 4;
        drop(oldest);
    }
    pthread_cond_broadcast(&wake); // the Mac may be there by now
    pthread_mutex_unlock(&lock);
    return uploads;
}
