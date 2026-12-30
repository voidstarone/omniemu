#include "gun_board.h"
#include <string.h>

void gun_board_init(gun_board *b) {
    memset(b, 0, sizeof *b);
    pthread_mutex_init(&b->lock, NULL);
}

void gun_board_put(gun_board *b, const guns *g) {
    pthread_mutex_lock(&b->lock);
    for (int i = 0; i < GUN_SLOTS; i++) {
        gun_view *v = &b->views[i];
        if (!g->is_there[i]) { *v = (gun_view){0}; continue; }
        uint8_t report[GUN_REPORT];
        gun_report(&g->guns[i], report);
        int x = report[1] | report[2] << 8, y = report[3] | report[4] << 8;
        uint16_t held = (uint16_t)(report[9] | report[10] << 8);
        v->is_there = 1;
        v->is_aimed = x || y; // it sends the corner when it sees nothing
        v->x = (float)x / GUN_AXIS_MAXIMUM;
        v->y = (float)y / GUN_AXIS_MAXIMUM;
        v->pressed |= (uint16_t)(held & ~v->held);
        v->held = held;
    }
    pthread_mutex_unlock(&b->lock);
}

void gun_board_take(gun_board *b, gun_view out[GUN_SLOTS]) {
    pthread_mutex_lock(&b->lock);
    memcpy(out, b->views, sizeof b->views);
    for (int i = 0; i < GUN_SLOTS; i++) b->views[i].pressed = 0;
    pthread_mutex_unlock(&b->lock);
}
