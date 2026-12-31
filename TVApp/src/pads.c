#include "pads.h"
#include <string.h>
#include "library.h"

static const char *const places[] = {"", "tv", "mac"};
static const char *const presses[] = {"up", "down", "left", "right", "ok", "back", "menu"};

static int find(const char *word, const char *const *words, int count) {
    for (int i = 0; i < count; i++) if (strcmp(word, words[i]) == 0) return i;
    return -1;
}

const char *pad_place_word(pad_place place) { return places[place]; }

pad_place pad_news_parse(char *text, pad_presses *pressed, int *lends) {
    pad_place place = PADS_UNKNOWN;
    char *rest = text, *f[2];
    *lends = 0;
    for (int fields; (fields = next_line(&rest, f, 2)) >= 0;) {
        if (fields > 0 && strcmp(f[0], "lend") == 0) *lends = 1;
        if (fields != 2) continue;
        if (strcmp(f[0], "pads") == 0) {
            int known = find(f[1], places, 3);
            place = known > 0 ? (pad_place)known : PADS_UNKNOWN;
        } else if (strcmp(f[0], "press") == 0) {
            int press = find(f[1], presses, 7);
            if (press >= 0 && pressed->count < PRESSES_MOST) pressed->all[pressed->count++] = (pad_press)press;
        }
    }
    return place;
}

static void use(pad_press press, pad_reach reach, input *in) {
    if (press == PAD_MENU) { in->menu = 1; return; }
    if (reach == PADS_OPEN_MENU || (reach == PADS_STAY && press == PAD_BACK)) return;
    switch (press) {
    case PAD_UP: in->down--; break;
    case PAD_DOWN: in->down++; break;
    case PAD_LEFT: in->across--; in->remote_across--; break;
    case PAD_RIGHT: in->across++; in->remote_across++; break;
    case PAD_OK: in->ok = in->remote_ok = 1; break;
    case PAD_BACK: in->back = in->remote_back = 1; break;
    case PAD_MENU: break;
    }
}

void pads_use(const pad_presses *pressed, pad_reach reach, input *in) {
    for (int i = 0; i < pressed->count; i++) use(pressed->all[i], reach, in);
}
