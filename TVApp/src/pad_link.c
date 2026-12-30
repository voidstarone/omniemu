#include "pad_link.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "http.h"

enum { LOOK_AGAIN_US = 200000, RETRY_US = 900000, LOST_AFTER = 2 };

static void put(pad_link *l, pad_place place, const pad_presses *pressed) {
    pthread_mutex_lock(&l->lock);
    int is_heard = !l->is_away;
    l->place = is_heard ? place : PADS_UNKNOWN;
    for (int i = 0; is_heard && i < pressed->count && l->pressed.count < PRESSES_MOST; i++)
        l->pressed.all[l->pressed.count++] = pressed->all[i];
    pthread_mutex_unlock(&l->lock);
}

static void *run(void *argument) {
    pad_link *l = argument;
    int lost = 0;
    for (;;) {
        pthread_mutex_lock(&l->lock);
        int runs = l->runs, is_away = l->is_away;
        pad_place known = l->place;
        pthread_mutex_unlock(&l->lock);
        if (!runs) return NULL;

        struct in_addr address;
        char key[KEY_SIZE], path[32] = "/pads";
        pad_presses pressed = {0};
        if (is_away || !link_who(l->mac, &address, key)) { put(l, PADS_UNKNOWN, &pressed); usleep(LOOK_AGAIN_US); continue; }
        if (known != PADS_UNKNOWN) snprintf(path, sizeof path, "/pads?place=%s", pad_place_word(known));
        http_answer a = http_ask(address, key, "GET", path);
        pad_place place = a.status == 200 ? pad_news_parse(a.body, &pressed) : PADS_UNKNOWN;
        free(a.body);
        if (place != PADS_UNKNOWN) { lost = 0; put(l, place, &pressed); continue; }
        if (++lost >= LOST_AFTER) put(l, PADS_UNKNOWN, &pressed);
        usleep(RETRY_US);
    }
}

int pad_link_start(pad_link *l, mac_link *mac) {
    memset(l, 0, sizeof *l);
    l->mac = mac;
    l->runs = 1;
    pthread_mutex_init(&l->lock, NULL);
    return pthread_create(&l->thread, NULL, run, l) == 0 ? 0 : -1;
}

// The Mac may take two seconds to answer, too long to wait for when the app closes.
void pad_link_stop(pad_link *l) {
    pthread_mutex_lock(&l->lock);
    l->runs = 0;
    pthread_mutex_unlock(&l->lock);
    pthread_detach(l->thread);
}

void pad_link_rest(pad_link *l, int is_away) {
    pthread_mutex_lock(&l->lock);
    if (is_away) l->pressed.count = 0;
    l->is_away = is_away;
    pthread_mutex_unlock(&l->lock);
}

pad_place pad_link_place(pad_link *l) {
    pthread_mutex_lock(&l->lock);
    pad_place place = l->place;
    pthread_mutex_unlock(&l->lock);
    return place;
}

pad_presses pad_link_take(pad_link *l) {
    pthread_mutex_lock(&l->lock);
    pad_presses pressed = l->pressed;
    l->pressed.count = 0;
    pthread_mutex_unlock(&l->lock);
    return pressed;
}
