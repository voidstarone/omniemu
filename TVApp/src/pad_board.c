#include "pad_board.h"
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int pad_board_init(pad_board *b) {
    memset(b, 0, sizeof *b);
    pthread_mutex_init(&b->lock, NULL);
    if (pipe(b->wake) != 0) { perror("pipe"); return -1; }
    for (int i = 0; i < 2; i++) fcntl(b->wake[i], F_SETFL, O_NONBLOCK);
    return 0;
}

static pad_slot *slot_of(pad_board *b, int owner) {
    for (int i = 0; i < PAD_SLOTS; i++) if (b->slots[i].is_there && b->slots[i].owner == owner) return &b->slots[i];
    return NULL;
}

static pad_slot *new_slot(pad_board *b, int owner) {
    for (int i = 0; i < PAD_SLOTS; i++) {
        if (b->slots[i].is_there) continue;
        b->slots[i] = (pad_slot){.is_there = 1, .owner = owner};
        b->shakes[i] = 0;
        return &b->slots[i];
    }
    return NULL;
}

static void wake(pad_board *b) {
    if (write(b->wake[1], "", 1) < 0) return; // full, so it wakes anyway
}

void pad_board_put(pad_board *b, int owner, const pad_state *s) {
    pthread_mutex_lock(&b->lock);
    pad_slot *slot = slot_of(b, owner);
    int is_new = !slot;
    if (is_new) slot = new_slot(b, owner);
    int changes = slot && (is_new || memcmp(&slot->state, s, sizeof *s) != 0);
    if (changes) {
        slot->pressed |= s->buttons;
        slot->state = *s;
        slot->has_changed = 1;
    }
    pthread_mutex_unlock(&b->lock);
    if (changes) wake(b);
}

void pad_board_remove(pad_board *b, int owner) {
    pthread_mutex_lock(&b->lock);
    pad_slot *slot = slot_of(b, owner);
    if (slot) *slot = (pad_slot){0};
    pthread_mutex_unlock(&b->lock);
}

void pad_board_take(pad_board *b, pad_slot out[PAD_SLOTS]) {
    char woken[64];
    while (read(b->wake[0], woken, sizeof woken) > 0) {}
    int is_late = 0;
    pthread_mutex_lock(&b->lock);
    memcpy(out, b->slots, sizeof b->slots);
    for (int i = 0; i < PAD_SLOTS; i++) {
        pad_slot *slot = &b->slots[i];
        out[i].state.buttons |= slot->pressed;
        slot->has_changed = (slot->pressed & ~slot->state.buttons) != 0;
        slot->pressed = 0;
        is_late |= slot->has_changed;
    }
    pthread_mutex_unlock(&b->lock);
    if (is_late) wake(b);
}

void pad_board_look(pad_board *b, pad_slot out[PAD_SLOTS]) {
    pthread_mutex_lock(&b->lock);
    memcpy(out, b->slots, sizeof b->slots);
    pthread_mutex_unlock(&b->lock);
}

void pad_board_shake(pad_board *b, const uint8_t strengths[PAD_SLOTS]) {
    pthread_mutex_lock(&b->lock);
    memcpy(b->shakes, strengths, sizeof b->shakes);
    b->has_shakes = 1;
    pthread_mutex_unlock(&b->lock);
}

void pad_board_rest(pad_board *b) {
    pthread_mutex_lock(&b->lock);
    memset(b->shakes, 0, sizeof b->shakes);
    b->has_shakes = 0;
    pthread_mutex_unlock(&b->lock);
}

uint8_t pad_board_strength(pad_board *b, int owner) {
    pthread_mutex_lock(&b->lock);
    pad_slot *slot = slot_of(b, owner);
    uint8_t strength = slot ? b->shakes[slot - b->slots] : 0;
    pthread_mutex_unlock(&b->lock);
    return strength;
}

int pad_board_has_shakes(pad_board *b) {
    pthread_mutex_lock(&b->lock);
    int has = b->has_shakes;
    pthread_mutex_unlock(&b->lock);
    return has;
}
