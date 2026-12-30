#include "gun_choice.h"

// A gun starts anew now and then, and is gone for a moment.
enum { GONE_AFTER_MS = 4000 };

void gun_choice_update(gun_choice *c, int guns, int has_gun_games, int64_t now) {
    if (guns) {
        c->gone_since = 0;
        if (c->is_there || !has_gun_games) return;
        c->is_there = 1;
        c->asks = !c->only_guns;
        return;
    }
    if (!c->is_there) return;
    if (!c->gone_since) c->gone_since = now;
    if (now - c->gone_since < GONE_AFTER_MS) return;
    *c = (gun_choice){0}; // all games again, and a question the next time
}

void gun_choice_answer(gun_choice *c, int only_guns) {
    c->asks = 0;
    c->only_guns = only_guns;
}
